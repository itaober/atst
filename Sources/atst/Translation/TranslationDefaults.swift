enum TranslationDefaults {
    static var systemPrompt: String {
        L.pick(
            """
            Translate naturally and accurately. Preserve paragraph breaks, lists, code, paths, URLs and error codes. Translate the prose in error messages.
            For a term on its own, give the common meanings. In context, give only the intended meaning. Preserve names without a conventional translation. Don't guess spellings.
            """,
            """
            译文要自然、准确。保留段落、列表、代码、路径、网址和错误码，翻译报错中的说明文字。
            单独查词时列常用义项。放在句子里时，只给符合上下文的译法。专名没有通用译名就保留原文，不猜测拼写。
            """
        )
    }

    static var smartExplanationPrompt: String {
        L.pick(
            """
            For a word or short phrase, give the part of speech and a short example with a translation. For a technical term or product, explain what it does in one sentence.
            For longer text, briefly explain only relevant idioms or technical terms. Otherwise leave the note empty.
            """,
            """
            单词和短语注明词性，给出简短例句和译文。技术术语和产品用一句话介绍用途。
            整句或段落只解释影响理解的习语、术语，没有要补充的内容就留空。
            """
        )
    }
}
