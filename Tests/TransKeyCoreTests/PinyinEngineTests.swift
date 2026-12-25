import Testing
@testable import TransKeyCore

@Suite("Pinyin Engine Tests")
struct PinyinEngineTests {
    private let segmenter = PinyinSegmenter()
    private let engine = PinyinEngine()

    @Test("Segments continuous pinyin into accurate Mandarin syllables")
    func segmentContinuousSentence() {
        let paths = segmenter.segment("mingtianxiawusandiankaihui")
        #expect(paths.first?.syllables == ["ming", "tian", "xia", "wu", "san", "dian", "kai", "hui"])
    }

    @Test("Respects explicit apostrophe boundaries like xi'an")
    func segmentApostropheBoundary() {
        let paths = segmenter.segment("xi'an")
        #expect(paths.first?.syllables == ["xi", "an"])
    }

    @Test("Viterbi full-sentence decoding converts everyday work sentence on #1 candidate")
    func viterbiFullSentence() {
        let result = engine.query("mingtianxiawusandiankaihui")
        #expect(result.candidates.first?.text == "明天下午三点开会")
    }

    @Test("Converts greetings and translation phrases accurately")
    func greetingsAndTranslationPhrases() {
        let nh = engine.query("nihao")
        #expect(nh.candidates.first?.text == "你好")

        let fy = engine.query("fanyichengriyu")
        #expect(fy.candidates.first?.text == "翻译成日语")

        let tq = engine.query("jintiantianqizhenhao")
        #expect(tq.candidates.first?.text == "今天天气真好")
    }

    @Test("Supports jianpin initial abbreviations")
    func jianpinAbbreviations() {
        let nh = engine.query("nh")
        #expect(nh.candidates.contains(where: { $0.text == "你好" }))

        let mt = engine.query("mt")
        #expect(mt.candidates.contains(where: { $0.text == "明天" }))
    }

    @Test("Supports v -> ü mapping for lv and nv")
    func vToUmlautMapping() {
        let lv = engine.query("lvyou")
        #expect(lv.candidates.first?.text == "旅游")
    }

    @Test("Partial candidate selection leaves remaining syllables intact")
    func partialSelectionRemainder() {
        let query = engine.query("mingtiankaihui")
        let remaining = engine.remainingRawInput(afterConsuming: 2, from: query)
        #expect(remaining == "kaihui")
    }

    @Test("Converts everyday complex Chinese sentences accurately with 46k+ corpus lexicon")
    func everydayComplexSentences() {
        let s1 = engine.query("zhegejiemian")
        #expect(s1.candidates.first?.text == "这个界面")

        let s2 = engine.query("fuzhizhantie")
        #expect(s2.candidates.first?.text == "复制粘贴")

        let s3 = engine.query("kanbuqingchu")
        #expect(s3.candidates.first?.text == "看不清楚")

        let s4 = engine.query("shurufa")
        #expect(s4.candidates.first?.text == "输入法")

        let s5 = engine.query("houxuanci")
        #expect(s5.candidates.first?.text == "候选词")
    }

    @Test("User frequency learning boosts selected candidate")
    func userLearningBoostsRank() {
        let tempLexicon = PinyinLexicon(userDictURL: nil)
        tempLexicon.loadFromTSV("ce shi\t测试\t50000\nce shi\t侧室\t45000\n")
        let customEngine = PinyinEngine(lexicon: tempLexicon)

        let before = customEngine.query("ceshi")
        #expect(before.candidates.first?.text == "测试")

        if let second = before.candidates.first(where: { $0.text == "侧室" }) {
            customEngine.recordSelection(second)
        }
        let after = customEngine.query("ceshi")
        #expect(after.candidates.first?.text == "侧室")
    }
}
