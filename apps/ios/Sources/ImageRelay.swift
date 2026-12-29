import AVFoundation
import PadClientCore
import PadProtocol
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ImageRelay: View {
    let client: PadLANClient
    @Binding var presentation: Presentation
    let onChoose: () -> Void

    @Environment(\.openURL) private var openURL
    @State private var selection: PhotosPickerItem?
    @State private var capturedPhoto: UIImage?

    struct Presentation {
        fileprivate enum Picker { case photos, files, requestingCamera, camera, cameraDenied }
        fileprivate var picker: Picker?
        fileprivate var error: String?
        fileprivate var destination: Attachment.Destination?
        fileprivate var preview: Attachment?

        var isPresented: Bool {
            picker != nil || error != nil || preview != nil
        }
    }

    private func isPresented(_ picker: Presentation.Picker) -> Binding<Bool> {
        Binding(get: { presentation.picker == picker }, set: { showing in
            if showing { presentation.picker = picker }
            else if presentation.picker == picker { presentation.picker = nil }
        })
    }

    var body: some View {
        Menu {
            Button("选照片", systemImage: "photo.on.rectangle") {
                if begin() { presentation.picker = .photos }
            }
            .accessibilityIdentifier("yunpad.image.pick")
            Button("拍照", systemImage: "camera") {
                if begin() { presentation.picker = .requestingCamera }
            }
            .accessibilityIdentifier("yunpad.image.camera")
            PasteButton(supportedContentTypes: [.image]) { providers in
                guard let provider = providers.first, begin() else { return }
                preview(.clipboard(provider))
            }
            .accessibilityLabel("从手机剪贴板粘贴图片")
            .accessibilityIdentifier("yunpad.image.clipboard")
            Button("选文件", systemImage: "folder") {
                if begin(file: true) { presentation.picker = .files }
            }
            .accessibilityIdentifier("yunpad.file.pick")
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 20, weight: .medium))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Circle())
        }
        .menuOrder(.priority)
        .relayButton()
        .accessibilityLabel("添加附件")
        .accessibilityHint("选照片、拍照、粘贴图片或选文件，确认后粘贴到 Mac")
        .accessibilityIdentifier("yunpad.image")
        .photosPicker(isPresented: isPresented(.photos), selection: $selection, matching: .images)
        .onChange(of: selection) { _, item in
            guard let item else { return }
            selection = nil
            preview(.photo(item))
        }
        .fileImporter(isPresented: isPresented(.files), allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): preview(.file(url))
            case .failure: presentation.error = "无法打开文件，请重新选择。"
            }
        }
        .task(id: presentation.picker == .requestingCamera) {
            guard presentation.picker == .requestingCamera else { return }
            await openCamera()
        }
        .fullScreenCover(isPresented: isPresented(.camera), onDismiss: {
            guard let capturedPhoto else { return }
            self.capturedPhoto = nil
            preview(.camera(capturedPhoto))
        }) {
            PhotoCamera { image in
                guard let image else {
                    presentation.error = "无法读取拍摄的照片，请重试。"
                    return
                }
                capturedPhoto = image
            }
            .ignoresSafeArea()
        }
        .alert("需要相机权限", isPresented: isPresented(.cameraDenied)) {
            Button("取消", role: .cancel) {}
            Button("前往设置") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        } message: {
            Text("请在设置中允许云板使用相机。")
        }
        .alert("无法添加附件", isPresented: Binding(
            get: { presentation.error != nil },
            set: { if !$0 { presentation.error = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(presentation.error ?? "")
        }
        .popover(item: $presentation.preview) { attachment in
            AttachmentPreview(client: client, attachment: attachment)
                .presentationCompactAdaptation(.popover)
        }
    }

    // Pin the destination before leaving for a picker, even if the Mac changes apps while it is open.
    private func begin(file: Bool = false) -> Bool {
        guard client.pendingApprovalRequest == nil else { return false }
        guard client.isConnected, let session = client.activeSessionID else {
            presentation.error = "请先连接 Mac。"
            return false
        }
        guard file ? client.supportsFilePaste : client.supportsImagePaste else {
            presentation.error = "请先更新 Mac 端云板。"
            return false
        }
        guard let target = client.hostFrontmostBundleID, !target.isEmpty else {
            presentation.error = "请先点入 Mac 上支持附件的输入框。"
            return false
        }
        onChoose()
        presentation.destination = .init(session: session, target: target, app: client.hostFrontmostApp ?? "Mac")
        return true
    }

    private func preview(_ source: Attachment.Source) {
        guard let destination = presentation.destination, client.pendingApprovalRequest == nil else { return }
        presentation.destination = nil
        presentation.preview = Attachment(destination: destination, source: source)
    }

    private func openCamera() async {
        guard UIImagePickerController.isSourceTypeAvailable(.camera),
              AVCaptureDevice.authorizationStatus(for: .video) != .restricted else {
            presentation.picker = nil
            presentation.error = "相机不可用，请从相册选择图片。"
            return
        }
        let granted = await AVCaptureDevice.requestAccess(for: .video)
        guard !Task.isCancelled, presentation.picker == .requestingCamera else { return }
        presentation.picker = granted ? .camera : .cameraDenied
    }
}

private struct Attachment: Identifiable {
    struct Destination {
        let session: UUID
        let target: String
        let app: String
    }

    enum Source {
        case photo(PhotosPickerItem)
        case camera(UIImage)
        case clipboard(NSItemProvider)
        case file(URL)
    }

    let id = UUID()
    let destination: Destination
    let source: Source
}

private struct AttachmentPreview: View {
    let client: PadLANClient
    let attachment: Attachment

    private let previewWidth: CGFloat = 244
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var prepared: Data?
    @State private var preview: UIImage?
    @State private var progress = 0.0
    @State private var sending = false
    @State private var pasted = false
    @State private var message: String?

    private var fileName: String? {
        if case let .file(url) = attachment.source { return url.lastPathComponent }
        return nil
    }

    private var previewHeight: CGFloat { verticalSizeClass == .compact ? 124 : 168 }

    private var destinationError: String? {
        let destination = attachment.destination
        guard client.isConnected, destination.session == client.activeSessionID else {
            return "连接已改变，请重新选择附件。"
        }
        guard destination.target == client.hostFrontmostBundleID else {
            return "请在 Mac 上切回「" + destination.app + "」，或重新选择附件。"
        }
        return nil
    }

    var body: some View {
        VStack(spacing: 12) {
            if let preview {
                Image(uiImage: preview).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .frame(width: previewWidth, height: previewHeight)
                    .accessibilityLabel("待粘贴的图片")
            } else if let fileName, let prepared {
                Label(fileName, systemImage: "doc.fill")
                    .font(.headline).lineLimit(3).truncationMode(.middle)
                Text(prepared.count.formatted(.byteCount(style: .file))).foregroundStyle(.secondary)
                if sending { ProgressView(value: progress) }
            } else if message == nil {
                ProgressView("正在准备附件…").frame(height: fileName == nil ? previewHeight : 72)
            }
            if let detail = pasted ? message : destinationError ?? message {
                Text(detail).font(.callout).foregroundStyle(pasted ? Color.secondary : Color.orange)
            }
            HStack(spacing: 10) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .relayButton()
                .accessibilityLabel(pasted ? "完成" : "取消粘贴")
                .accessibilityIdentifier("yunpad.image.cancel")
                if !pasted, destinationError == nil, prepared != nil || message == nil {
                    Button(action: send) {
                        Text("粘贴到 " + attachment.destination.app)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                            .opacity(sending ? 0 : 1)
                            .frame(maxWidth: .infinity, minHeight: 32)
                            .overlay { if sending { ProgressView() } }
                    }
                    .padButtonStyle(prominent: true)
                    .disabled(prepared == nil || client.pendingApprovalRequest != nil)
                    .accessibilityHint("仅粘贴附件，不会自动回车")
                    .accessibilityIdentifier("yunpad.image.confirm")
                }
            }
            .disabled(sending)
        }
        .multilineTextAlignment(.center)
        .frame(width: previewWidth)
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .interactiveDismissDisabled(sending)
        .task { await prepare() }
    }

    private func prepare() async {
        let original: Data?
        switch attachment.source {
        case .file(let url):
            do {
                let data = try await Task.detached(priority: .userInitiated) { try Self.readFile(url) }.value
                guard !data.isEmpty else { message = "不能发送空文件。"; return }
                prepared = data
            } catch CocoaError.fileReadTooLarge {
                message = "文件超过 20 MiB，请选择较小的文件。"
            } catch {
                message = "无法读取文件，请确认已下载且文件名有效。"
            }
            return
        case .photo(let item):
            original = try? await item.loadTransferable(type: Data.self)
        case .camera(let image):
            original = await Task.detached(priority: .userInitiated) {
                image.jpegData(compressionQuality: 0.95)
            }.value
        case .clipboard(let provider):
            guard let type = provider.registeredTypeIdentifiers.first(where: {
                UTType($0)?.conforms(to: .image) == true
            }) else {
                message = "请先在手机上复制一张图片。"
                return
            }
            original = await withCheckedContinuation { continuation in
                provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
                    continuation.resume(returning: data)
                }
            }
        }
        guard !Task.isCancelled else { return }
        let data = await Task.detached(priority: .userInitiated) {
            original.flatMap(PadImageEncoder.prepare)
        }.value
        guard let data, let image = UIImage(data: data) else {
            message = "无法读取这张图片，请换一张或重试。"
            return
        }
        preview = image
        prepared = data
    }

    nonisolated private static func readFile(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, PadFileChunk.validName(url.lastPathComponent) else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        guard (info.fileSize ?? 0) <= PadFileChunk.maxBytes else {
            throw CocoaError(.fileReadTooLarge)
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var bytes = Data()
        while let part = try handle.read(upToCount: PadFileChunk.chunkBytes), !part.isEmpty {
            guard bytes.count + part.count <= PadFileChunk.maxBytes else {
                throw CocoaError(.fileReadTooLarge)
            }
            bytes.append(part)
        }
        return bytes
    }

    private func send() {
        guard let data = prepared, destinationError == nil, !sending, !pasted,
              client.pendingApprovalRequest == nil else { return }
        let destination = attachment.destination
        sending = true
        message = nil
        let completion: @MainActor (Bool, String?) -> Void = { ok, detail in
            sending = false
            pasted = ok
            message = detail ?? (ok ? nil : "粘贴失败，请检查 Mac。")
            HapticEngine.shared.play(ok ? .click : .destructive)
            if ok && detail == nil { dismiss() }
        }
        if let fileName {
            progress = 0
            client.sendPasteFile(name: fileName, data: data, sessionID: destination.session,
                                 targetBundleID: destination.target, progress: { progress = $0 }, completion: completion)
        } else {
            client.sendPasteImage(data: data, sessionID: destination.session,
                                  targetBundleID: destination.target, completion: completion)
        }
    }
}

private struct PhotoCamera: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    let onCapture: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = [UTType.image.identifier]
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: PhotoCamera

        init(parent: PhotoCamera) { self.parent = parent }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            parent.onCapture(info[.originalImage] as? UIImage)
            parent.dismiss()
        }
    }
}
