import SwiftUI

struct PiAttachmentPreview: View {
    let confirmation: PiAttachmentConfirmation
    let cancel: () -> Void
    let confirm: () -> Void

    private var actionTitle: String {
        switch confirmation.action {
        case .send: "转为正文并发送"
        case .enqueue: "转为正文并排队"
        case .interject: "转为正文并插话"
        }
    }

    var body: some View {
        let review = confirmation.review
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            Text("将附件转为正文？")
                .font(DS.Typography.title)
            Text("当前 Pi 适配器未开启内嵌资源。确认后，下列文件的内容将随正文发送并保存在对话中。")
                .font(DS.Typography.control)
                .fixedSize(horizontal: false, vertical: true)
            let names = review.textFiles.joined(separator: "、")
            Text(names)
                .font(DS.Typography.controlMedium)
                .lineLimit(2)
                .help(names)
            ScrollView {
                Text(verbatim: review.text)
                    .font(DS.Typography.code)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(DS.Space.lg)
            }
            .frame(height: DS.Size.toolDetailMaxHeight)
            .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md))
            HStack(spacing: DS.Space.md) {
                Text("\(review.textFiles.count) 个文本文件 · \(review.imagePaths.count) 张图片")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
                Spacer()
                ActionButton("取消", action: cancel)
                    .keyboardShortcut(.cancelAction)
                ActionButton(actionTitle, variant: .primary, action: confirm)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .foregroundStyle(DS.Color.contentPrimary)
        .padding(DS.Space.xxl)
        .frame(width: DS.Size.windowMinWidth)
    }
}
