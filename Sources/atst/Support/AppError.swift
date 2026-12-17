import Foundation

enum AppError: LocalizedError {
    case accessibilityPermissionRequired
    case noSelectedText
    case invalidAIBaseURL
    case invalidAIConfiguration
    case invalidAzureConfiguration
    case noTextModelConfigured
    case noScreenshotModelConfigured
    case aiRequestFailed(Int)
    case aiUnavailable
    case aiTimedOut
    case incompleteTranslation
    case aiReplyMalformed
    case aiReplyInterrupted
    case aiReplyTooLong
    case aiReplyRefused
    case providerRequestFailed(name: String, detail: String)
    case providerUnavailable(name: String, detail: String)
    case providerCoolingDown(name: String)
    case textTooLong
    case emptyTranslation
    case noScreenshotText
    case visionModelUnsupported
    case screenRecordingPermissionRequired
    case screenshotCancelled
    case screenshotFailed(String)

    var errorDescription: String? {
        switch self {
        case .accessibilityPermissionRequired:
            return L.pick("\(Permission.accessibility.name) permission required", "需要\(Permission.accessibility.name)权限")
        case .noSelectedText:
            return L.pick("No selected text", "没有取到选中的文本")
        case .invalidAIBaseURL:
            return L.pick("Invalid AI service address", "AI 服务地址无效")
        case .invalidAIConfiguration:
            return L.pick("Check the AI settings", "请检查 AI 设置")
        case .invalidAzureConfiguration:
            return L.pick("Check your Azure settings", "请检查 Azure 设置")
        case .noTextModelConfigured:
            return L.pick("Translation model not configured", "还没有配置翻译模型")
        case .noScreenshotModelConfigured:
            return L.pick("Screenshot model not configured", "还没有配置截图模型")
        case .aiUnavailable:
            return L.pick("Can't reach AI service", "AI 服务无法连接")
        case .aiTimedOut:
            return L.pick("AI request timed out", "AI 请求超时")
        case .aiRequestFailed(401), .aiRequestFailed(403):
            return L.pick("AI access denied", "AI 服务拒绝了访问")
        case .aiRequestFailed(429):
            return L.pick("AI request limit reached", "AI 请求已达上限")
        case .aiRequestFailed(let status):
            return L.pick("AI request failed (HTTP \(status))", "AI 请求失败（HTTP \(status)）")
        case .incompleteTranslation:
            return L.pick("Incomplete translation", "未收到完整译文")
        case .aiReplyMalformed:
            return L.pick("Reply in the wrong format, discarded", "回复格式不对，已丢弃")
        case .aiReplyInterrupted:
            return L.pick("Reply stopped partway", "回复中途断了")
        case .aiReplyTooLong:
            return L.pick("Reply too long, cut off", "回复太长，被截断了")
        case .aiReplyRefused:
            return L.pick("The model declined this text", "模型拒绝翻译这段内容")
        case .providerUnavailable(let name, _):
            return L.pick("Can't reach \(name)", "\(name) 无法连接")
        case .providerRequestFailed(let name, _):
            return L.pick("\(name) request failed", "\(name) 请求失败")
        case .providerCoolingDown(let name):
            return L.pick("\(name) paused after repeated failures", "\(name) 连续失败，已暂停")
        case .textTooLong:
            return L.pick("Text is too long", "原文太长")
        case .emptyTranslation:
            return L.pick("No translation received", "未收到译文")
        case .noScreenshotText:
            return L.pick("No readable text found", "没识别到文字")
        case .visionModelUnsupported:
            return L.pick("This model does not accept images", "此模型不支持图片")
        case .screenRecordingPermissionRequired:
            return L.pick("\(Permission.screenRecording.name) permission required", "需要\(Permission.screenRecording.name)权限")
        case .screenshotCancelled:
            return L.pick("Screenshot cancelled", "已取消截图")
        case .screenshotFailed:
            return L.pick("Screenshot failed", "截图失败")
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .accessibilityPermissionRequired:
            return PermissionChecker.usesProtectionOverride
                ? L.pick(
                    "atst needs it for the whole Mac to read the text you select in any app.",
                    "atst 要读取各个 App 里选中的文字，需要对整台 Mac 开启。"
                )
                : L.pick(
                    "atst needs it to read the text you select.",
                    "atst 要读取你选中的文字才能翻译。"
                )
        case .noSelectedText:
            return L.pick("Select text or type it in the translation window.", "请选中文字，或在翻译窗口输入。")
        case .invalidAIBaseURL:
            return L.pick(
                "Enter an HTTPS address or use HTTP on this Mac. Remove any query, fragment or sign-in details.",
                "请填写 HTTPS 地址，本机可用 HTTP。移除链接参数、片段和登录信息。"
            )
        case .invalidAzureConfiguration:
            return L.pick("Check the region and access settings for your Translator resource.", "请核对 Azure 翻译资源的区域和访问设置。")
        case .noTextModelConfigured:
            return L.pick("Open settings and enter a translation model.", "请在设置中填写翻译模型。")
        case .noScreenshotModelConfigured, .visionModelUnsupported:
            return L.pick("Choose a model that accepts images in AI settings.", "请在 AI 设置中选择支持图片的截图模型。")
        case .aiUnavailable:
            return L.pick("Check the network and the AI service address.", "请检查网络和 AI 服务地址。")
        case .aiTimedOut:
            return L.pick("Retry or increase the timeout in AI settings.", "请重试，或在 AI 设置中延长超时时间。")
        case .invalidAIConfiguration, .aiRequestFailed(401), .aiRequestFailed(403):
            return L.pick("Check your access to the selected model.", "请检查模型访问权限和凭据。")
        case .aiRequestFailed(429):
            return L.pick("Retry later or check your remaining quota.", "请稍后重试，或检查剩余额度。")
        case .aiRequestFailed(413):
            return L.pick("Retry with a smaller selection.", "请缩小选区后重试。")
        case .aiRequestFailed(400), .aiRequestFailed(404), .aiRequestFailed(422):
            return L.pick("Check the AI service address and model name.", "请核对 AI 服务地址和模型名称。")
        case .aiRequestFailed, .providerCoolingDown:
            return L.pick("Retry later or choose another service.", "请稍后重试，或换一个翻译服务。")
        case .providerUnavailable(_, let detail), .providerRequestFailed(_, let detail):
            return detail
        case .emptyTranslation, .incompleteTranslation:
            return L.pick("Try again.", "请重试。")
        case .aiReplyMalformed:
            return L.pick("Trying again usually works.", "通常重试一次就好。")
        case .aiReplyInterrupted:
            return L.pick("The network or the service may be busy. Try again shortly.", "可能是网络或服务繁忙，稍后重试。")
        case .aiReplyTooLong, .textTooLong:
            return L.pick("Shorten the text, then try again.", "请缩短原文后重试。")
        case .aiReplyRefused:
            return L.pick("Rephrase it or use another service.", "换个说法，或换一个翻译服务。")
        case .noScreenshotText:
            return L.pick("Select the text area again or add a recognition language.", "请重新框选文字，或在截图设置中添加识别语言。")
        case .screenRecordingPermissionRequired:
            return L.pick(
                "atst needs it to read the area you select.",
                "atst 要读取你框选的区域才能识别文字。"
            )
        case .screenshotCancelled:
            return nil
        case .screenshotFailed(let detail):
            return detail
        }
    }
}

extension AppError {
    var isFixedInSettings: Bool {
        switch self {
        case .invalidAIBaseURL, .invalidAIConfiguration, .invalidAzureConfiguration, .noTextModelConfigured,
             .noScreenshotModelConfigured, .visionModelUnsupported,
             .aiRequestFailed(400), .aiRequestFailed(401), .aiRequestFailed(403), .aiRequestFailed(404), .aiRequestFailed(422):
            return true
        default:
            return false
        }
    }
}
