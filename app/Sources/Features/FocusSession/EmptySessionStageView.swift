import SwiftUI

struct EmptySessionStageView: View {
    let chat: Conversation
    var projectInfo: WorkspaceProject? = nil

    private var abbreviatedPath: String? {
        guard let rawPath = projectInfo?.path ?? chat.native?.cwd, !rawPath.isEmpty else {
            return nil
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if rawPath == home { return "~" }
        if rawPath.hasPrefix(home + "/") {
            return "~" + String(rawPath.dropFirst(home.count))
        }
        return rawPath
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            if chat.syncing {
                HStack(spacing: DS.Space.md) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在通过 ACP 回放会话记录…")
                        .font(DS.Typography.control)
                        .foregroundStyle(DS.Color.contentSecondary)
                }
            } else if chat.native != nil {
                AgentBadge(agent: chat.agent, model: chat.model, showsName: true)

                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text(chat.title)
                        .lineLimit(2)
                        .font(DS.Typography.title)
                        .tracking(DS.Typography.titleTracking)
                        .foregroundStyle(DS.Color.contentPrimary)

                    Text(chat.isExternallyLocked ? "本地暂无可显示的会话记录。" : "原会话暂无可显示的正文记录，发送消息将继续该 ACP 会话。")
                        .font(DS.Typography.control)
                        .foregroundStyle(DS.Color.contentSecondary)
                }
            } else {
                AgentBadge(agent: chat.agent, model: chat.model, showsName: true)

                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text(chat.project ?? "独立对话")
                        .font(DS.Typography.title)
                        .tracking(DS.Typography.titleTracking)
                        .foregroundStyle(DS.Color.contentPrimary)

                    if let path = abbreviatedPath {
                        HStack(spacing: DS.Space.xs) {
                            Image(systemName: "folder")
                                .font(DS.Typography.caption)
                            Text(path)
                                .font(DS.Typography.code)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .foregroundStyle(DS.Color.contentSecondary)
                    } else {
                        Text("未绑定项目目录，将在独立工作目录中与 \(chat.agent.rawValue) 对话。")
                            .font(DS.Typography.control)
                            .foregroundStyle(DS.Color.contentSecondary)
                    }
                }
            }
        }
        .padding(.top, DS.Space.xxxl)
        .padding(.top, DS.Space.xxl)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Keep the error separate from the saved conversation and the composer.
struct SessionSyncFailureView: View {
    let chat: Conversation
    let reason: String
    let projectMissing: Bool
    let retry: () -> Void

    private var title: String {
        if chat.syncing { return "正在重新加载 \(chat.agent.rawValue) 会话…" }
        if chat.blocks.isEmpty { return "无法加载 \(chat.agent.rawValue) 会话" }
        return "\(chat.agent.rawValue) 同步失败，当前显示本地记录"
    }

    var body: some View {
        HStack(alignment: .top, spacing: DS.Space.lg) {
            Image(systemName: "exclamationmark.circle")
                .font(DS.Typography.title)
                .foregroundStyle(DS.Color.statusWarning)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DS.Space.sm) {
                Text(title)
                    .font(DS.Typography.title)
                    .foregroundStyle(DS.Color.contentPrimary)
                Text(verbatim: projectMissing ? "项目目录不可访问。请在侧边栏右键重新定位目录。" : reason)
                    .font(DS.Typography.control)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .lineLimit(3)
                    .textSelection(.enabled)
                if let path = chat.native?.cwd, !path.isEmpty {
                    Label((path as NSString).abbreviatingWithTildeInPath, systemImage: "folder")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(path)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ActionButton("重试", systemImage: "arrow.clockwise", action: retry)
                .disabled(chat.syncing)
                .fixedSize()
        }
        .padding(DS.Space.xl)
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
    }
}

struct SessionStatusBanner: View {
    let icon: String
    let message: String
    var isWarning: Bool = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.md) {
            Image(systemName: icon)
                .font(DS.Typography.captionMedium)
                .foregroundStyle(isWarning ? DS.Color.statusWarning : DS.Color.contentSecondary)

            Text(message)
                .font(DS.Typography.control)
                .foregroundStyle(DS.Color.contentSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, DS.Space.lg)
        .padding(.vertical, DS.Space.md)
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
    }
}
