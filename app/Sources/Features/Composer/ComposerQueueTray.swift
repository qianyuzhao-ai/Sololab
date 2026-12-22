import SwiftUI

struct ComposerQueueTray: View {
    let pendingInterjection: QueuedPrompt?
    let queuedPrompts: [QueuedPrompt]
    let isBusy: Bool
    let isSyncing: Bool
    let onCancelInterjection: () -> Void
    let onSendNext: () -> Void
    let onClearQueue: () -> Void
    let onInterjectItem: (UUID) -> Void
    let onEditItem: (UUID) -> Void
    let onRemoveItem: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let interjection = pendingInterjection {
                interjectionRow(interjection)
                if !queuedPrompts.isEmpty {
                    divider
                }
            }

            if !queuedPrompts.isEmpty {
                queueHeader
                divider
                queueRows
            }
        }
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
        )
    }

    private var divider: some View {
        Rectangle()
            .fill(DS.Color.borderSubtle)
            .frame(height: 0.5)
    }

    private func interjectionRow(_ item: QueuedPrompt) -> some View {
        HStack(spacing: DS.Space.sm) {
            Image(systemName: "bolt.fill")
                .font(DS.Typography.captionMedium)
                .foregroundStyle(DS.Color.statusWarning)
                .accessibilityHidden(true)

            Text("正在插话")
                .font(DS.Typography.captionMedium)
                .foregroundStyle(DS.Color.contentSecondary)

            Text(verbatim: item.summary)
                .font(DS.Typography.control)
                .foregroundStyle(DS.Color.contentPrimary)
                .lineLimit(1)
                .truncationMode(.tail)

            if !item.files.isEmpty && !item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                attachmentBadge(count: item.files.count)
            }

            Spacer(minLength: DS.Space.xs)

            IconButton("xmark", label: "取消插话并放回输入框", size: .mini) {
                onCancelInterjection()
            }
        }
        .padding(.horizontal, DS.Space.md)
        .padding(.vertical, DS.Space.sm)
    }

    private var queueHeader: some View {
        HStack(spacing: DS.Space.sm) {
            Image(systemName: "text.append")
                .font(DS.Typography.captionMedium)
                .foregroundStyle(DS.Color.contentSecondary)
                .accessibilityHidden(true)

            Text(isBusy ? "排队发送 · \(queuedPrompts.count)" : "待发送队列（已暂停）· \(queuedPrompts.count)")
                .font(DS.Typography.captionMedium)
                .monospacedDigit()
                .foregroundStyle(DS.Color.contentSecondary)

            Spacer(minLength: DS.Space.sm)

            if !isBusy {
                IconButton("play.fill", label: "继续发送队列", size: .mini) {
                    onSendNext()
                }
                .disabled(isSyncing)
            }

            IconButton("trash", label: "清空排队消息", size: .mini) {
                onClearQueue()
            }
        }
        .padding(.horizontal, DS.Space.md)
        .frame(height: DS.Size.controlSm)
    }

    private var queueRows: some View {
        BoundedScrollArea(maxHeight: DS.Size.editorMaxHeight, allowsHorizontalScroll: false) {
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                ForEach(Array(queuedPrompts.enumerated()), id: \.element.id) { index, item in
                    queueItemRow(index: index + 1, item: item)
                }
            }
            .padding(DS.Space.xs)
        }
    }

    private func queueItemRow(index: Int, item: QueuedPrompt) -> some View {
        HStack(spacing: DS.Space.sm) {
            Text("\(index)")
                .font(DS.Typography.caption)
                .monospacedDigit()
                .foregroundStyle(DS.Color.contentTertiary)
                .frame(width: DS.Size.iconLg, alignment: .center)

            Text(verbatim: item.summary)
                .font(DS.Typography.control)
                .foregroundStyle(DS.Color.contentPrimary)
                .lineLimit(1)
                .truncationMode(.tail)

            if !item.files.isEmpty && !item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                attachmentBadge(count: item.files.count)
            }

            Spacer(minLength: DS.Space.xs)

            IconButton(
                isBusy ? "bolt.fill" : "arrow.up",
                label: isBusy ? "插话发送（停止当前回复并立即发送）" : "立即发送",
                size: .mini
            ) {
                onInterjectItem(item.id)
            }
            .disabled(isSyncing)

            IconButton("pencil", label: "放回输入框编辑", size: .mini) {
                onEditItem(item.id)
            }

            IconButton("xmark", label: "移出队列", size: .mini) {
                onRemoveItem(item.id)
            }
        }
        .padding(.horizontal, DS.Space.sm)
        .padding(.vertical, DS.Space.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func attachmentBadge(count: Int) -> some View {
        HStack(spacing: DS.Space.xxs) {
            Image(systemName: "paperclip")
                .font(DS.Typography.caption)
            Text("\(count)")
                .font(DS.Typography.caption)
                .monospacedDigit()
        }
        .foregroundStyle(DS.Color.contentSecondary)
    }
}
