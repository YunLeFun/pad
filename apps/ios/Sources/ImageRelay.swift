import AVFoundation
import PadClientCore
import PadProtocol
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ImageRelay: View {
    let client: PadLANClient
    @Environment(\.dismiss) private var dismiss
    @State private var showingCamera = false
    @State private var cameraDenied = false
    @Environment(\.openURL) private var openURL
    @State private var selection: PhotosPickerItem?
    @State private var showingFiles = false
    @State private var fileName: String?
    @State private var progress = 0.0
    @State private var prepared: Data?
    @State private var loading = false
    @State private var sending = false
    @State private var message: String?
    @State private var pasted = false
    @State private var session: UUID?
    @State private var target: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if loading {
                        ProgressView("正在准备附件…").frame(height: 180)
                    } else if let fileName, let prepared {
                        VStack(spacing: 10) {
                            Image(systemName: "doc.fill").font(.largeTitle).foregroundStyle(.teal)
                            Text(fileName).font(.headline)
                            Text(prepared.count.formatted(.byteCount(style: .file))).foregroundStyle(.secondary)
                            if sending { ProgressView(value: progress) }
                        }
                        .frame(minHeight: 130)
                    } else if let prepared, let preview = UIImage(data: prepared) {
                        Image(uiImage: preview).resizable().scaledToFit()
                            .frame(maxHeight: 320).clipShape(RoundedRectangle(cornerRadius: 16))
                            .accessibilityLabel("待粘贴的图片")
                    } else {
                        Image(systemName: "paperclip")
                            .font(.system(size: 54)).foregroundStyle(.teal).frame(height: 130)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 125))], spacing: 12) {
                        imageSources
                        Button("选文件", systemImage: "folder") { showingFiles = true }
                            .accessibilityIdentifier("yunpad.file.pick")
                    }
                    .buttonStyle(.bordered)
                    .disabled(loading || sending)
                    if let message {
                        Text(message).font(.callout).foregroundStyle(pasted ? Color.secondary : Color.orange)
                    }
                    if !client.isConnected || !(fileName == nil ? client.supportsImagePaste : client.supportsFilePaste) {
                        Text(client.isConnected ? "请先更新 Mac 端云板。" : "请先连接 Mac。")
                    } else if let prepared, !pasted {
                        if session != client.activeSessionID || target == nil || target != client.hostFrontmostBundleID {
                            Text("连接或前台应用已改变，请回到原应用或重新选择附件。")
                        } else {
                            Button {
                                send(prepared)
                            } label: {
                                if sending { ProgressView() }
                                else { Label("粘贴到 " + (client.hostFrontmostApp ?? "Mac"), systemImage: "doc.on.clipboard") }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(sending || client.pendingApprovalRequest != nil)
                            .accessibilityIdentifier("yunpad.image.confirm")
                        }
                    }
                    Text("请先点入 Mac 上支持附件的输入框。一次可选一个文件（最大 20 MiB）。图片可能会压缩，附件不会自动回车发送。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center).padding()
            }
            .navigationTitle("粘贴附件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("完成") { dismiss() }.disabled(sending)
            }
        }
        .interactiveDismissDisabled(sending)
        .fileImporter(isPresented: $showingFiles, allowedContentTypes: [.data]) { result in
            guard case let .success(url) = result else {
                message = "无法打开文件，请重新选择。"
                return
            }
            begin()
            Task {
                defer { loading = false }
                do {
                    let data = try await Task.detached(priority: .userInitiated) {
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
                    }.value
                    guard !data.isEmpty else { message = "不能发送空文件。"; return }
                    fileName = url.lastPathComponent
                    prepared = data
                } catch CocoaError.fileReadTooLarge {
                    message = "文件超过 20 MiB，请选择较小的文件。"
                } catch {
                    message = "无法读取文件，请确认已下载且文件名有效。"
                }
            }
        }
        .fullScreenCover(isPresented: $showingCamera) {
            PhotoCamera { image in
                guard let image else {
                    message = "无法读取拍摄的照片，请重试。"
                    return
                }
                begin()
                Task {
                    let data = await Task.detached(priority: .userInitiated) {
                        image.jpegData(compressionQuality: 0.95)
                    }.value
                    await prepare(data)
                }
            }
            .ignoresSafeArea()
        }
        .alert("需要相机权限", isPresented: $cameraDenied) {
            Button("取消", role: .cancel) {}
            Button("前往设置") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        } message: {
            Text("请在设置中允许云板使用相机。")
        }
        .onChange(of: selection) { _, item in
            guard let item else { return }
            begin()
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                selection = nil
                await prepare(data)
            }
        }
    }

    @ViewBuilder
    private var imageSources: some View {
        Button("拍照", systemImage: "camera") {
            Task { await openCamera() }
        }
        .accessibilityIdentifier("yunpad.image.camera")
        PhotosPicker(selection: $selection, matching: .images) {
            Label("选照片", systemImage: "photo")
        }
        PasteButton(supportedContentTypes: [.image]) { providers in
            guard let provider = providers.first,
                  let type = provider.registeredTypeIdentifiers.first(where: {
                      UTType($0)?.conforms(to: .image) == true
                  }) else {
                message = "请先在手机上复制一张图片。"
                return
            }
            begin()
            provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
                Task { @MainActor in await prepare(data) }
            }
        }
        .accessibilityLabel("从手机剪贴板粘贴图片")
    }

    private func openCamera() async {
        guard UIImagePickerController.isSourceTypeAvailable(.camera),
              AVCaptureDevice.authorizationStatus(for: .video) != .restricted else {
            message = "相机不可用，请从相册选择图片。"
            return
        }
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            cameraDenied = true
            return
        }
        showingCamera = true
    }

    private func begin() {
        session = client.activeSessionID
        target = client.hostFrontmostBundleID
        loading = true
        pasted = false
        message = nil
        prepared = nil
        fileName = nil
    }

    private func prepare(_ data: Data?) async {
        prepared = await Task.detached(priority: .userInitiated) {
            data.flatMap(PadImageEncoder.prepare)
        }.value
        loading = false
        if prepared == nil { message = "无法读取这张图片，请换一张或重试。" }
    }

    private func send(_ data: Data) {
        guard let session, let target, !sending else { return }
        sending = true
        message = nil
        let completion: @MainActor (Bool, String?) -> Void = { ok, detail in
            sending = false
            pasted = ok
            message = detail ?? (ok ? "Mac 已执行粘贴，请检查输入框中的附件。" : "粘贴失败，请检查 Mac。")
            HapticEngine.shared.play(ok ? .click : .destructive)
            if ok && detail == nil { dismiss() }
        }
        if let fileName {
            progress = 0
            client.sendPasteFile(name: fileName, data: data, sessionID: session, targetBundleID: target,
                                 progress: { progress = $0 }, completion: completion)
        } else {
            client.sendPasteImage(data: data, sessionID: session, targetBundleID: target, completion: completion)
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
            parent.dismiss()
            parent.onCapture(info[.originalImage] as? UIImage)
        }
    }
}
