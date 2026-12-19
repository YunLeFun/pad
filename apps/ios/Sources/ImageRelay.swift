import PadClientCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ImageRelay: View {
    let client: PadLANClient
    @Environment(\.dismiss) private var dismiss
    @State private var selection: PhotosPickerItem?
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
                        ProgressView("正在准备图片…").frame(height: 180)
                    } else if let prepared, let preview = UIImage(data: prepared) {
                        Image(uiImage: preview).resizable().scaledToFit()
                            .frame(maxHeight: 320).clipShape(RoundedRectangle(cornerRadius: 16))
                            .accessibilityLabel("待粘贴的图片")
                    } else {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 54)).foregroundStyle(.teal).frame(height: 130)
                    }
                    HStack {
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
                    .buttonStyle(.bordered)
                    .disabled(loading || sending)
                    if let message {
                        Text(message).font(.callout).foregroundStyle(pasted ? Color.secondary : Color.orange)
                    }
                    if !client.isConnected || !client.supportsImagePaste {
                        Text(client.isConnected ? "请先更新 Mac 端云板。" : "请先连接 Mac。")
                    } else if let prepared, !pasted {
                        if session != client.activeSessionID || target == nil || target != client.hostFrontmostBundleID {
                            Text("连接或前台应用已改变，请回到原应用或重新选图。")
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
                    Text("请先点一下 Mac 上的目标输入框。图片可能会压缩，只粘贴，不自动回车。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center).padding()
            }
            .navigationTitle("粘贴图片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("完成") { dismiss() }.disabled(sending)
            }
        }
        .interactiveDismissDisabled(sending)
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

    private func begin() {
        session = client.activeSessionID
        target = client.hostFrontmostBundleID
        loading = true
        pasted = false
        message = nil
        prepared = nil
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
        client.sendPasteImage(data: data, sessionID: session, targetBundleID: target) { ok, detail in
            sending = false
            pasted = ok
            message = detail ?? (ok ? "Mac 已执行粘贴，请检查输入框中的图片。" : "粘贴失败，请检查 Mac。")
            HapticEngine.shared.play(ok ? .click : .destructive)
            if ok && detail == nil { dismiss() }
        }
    }
}
