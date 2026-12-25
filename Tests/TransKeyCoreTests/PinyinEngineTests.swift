import Foundation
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
        let tempLexicon = PinyinLexicon(userDictURL: nil, persistToDisk: false)
        tempLexicon.loadFromTSV("ce shi\t测试\t150000\nce shi\t侧室\t45000\n")
        let customEngine = PinyinEngine(lexicon: tempLexicon)

        let before = customEngine.query("ceshi")
        #expect(before.candidates.first?.text == "测试")

        if let second = before.candidates.first(where: { $0.text == "侧室" }) {
            customEngine.recordSelection(second)
        }
        let after = customEngine.query("ceshi")
        #expect(after.candidates.first?.text == "侧室")
    }

    @Test("User memory persists custom compound phrases across restarts and supports jianpin")
    func userMemoryPersistsAcrossRestartAndJianpin() throws {
        let tempFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("transkey_mem_test_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempFile) }

        // Session 1: learn a brand-new compound phrase `yi jian` -> `译键`
        let lex1 = PinyinLexicon(userDictURL: tempFile, persistToDisk: true)
        lex1.loadFromTSV("yi\t一\t194000\nyi\t译\t84000\njian\t见\t120000\njian\t键\t90000\nyi jian\t意见\t160000\n")
        lex1.recordSelection(pinyin: "yi jian", text: "译键")
        lex1.recordSelection(pinyin: "yi jian", text: "译键")
        lex1.flushToDisk()

        // Session 2: brand new lexicon instance loading from disk (simulating app restart!)
        let lex2 = PinyinLexicon(userDictURL: tempFile, persistToDisk: true)
        lex2.loadFromTSV("yi\t一\t194000\nyi\t译\t84000\njian\t见\t120000\njian\t键\t90000\nyi jian\t意见\t160000\n")
        lex2.loadUserMemory()
        let engine2 = PinyinEngine(lexicon: lex2)

        // Full pinyin should put learned `译键` at #1 over `意见`!
        let fullQuery = engine2.query("yijian")
        #expect(fullQuery.candidates.first?.text == "译键")

        // Jianpin `yj` should ALSO surface learned `译键` at #1!
        let jpQuery = engine2.query("yj")
        #expect(jpQuery.candidates.first?.text == "译键")

        // Deleting from memory restores default `意见` cleanly
        if let entry = lex2.allMemoryEntries().first(where: { $0.text == "译键" }) {
            lex2.removeMemoryEntry(id: entry.id)
        }
        let afterDelete = engine2.query("yijian")
        #expect(afterDelete.candidates.first?.text == "意见")
    }

    @Test("Bigram memory promotes habitual next word based on preceding context")
    func bigramContextPrediction() {
        let lex = PinyinLexicon(userDictURL: nil, persistToDisk: false)
        lex.loadFromTSV("da kai\t打开\t150000\nshe zhi\t设置\t140000\nshe zhi\t社址\t60000\n")
        let eng = PinyinEngine(lexicon: lex)

        // Learn that after `打开`, user prefers `社址` (contrived to prove bigram overcomes base gap)
        lex.recordSelection(pinyin: "she zhi", text: "社址", previousContext: "打开")
        // Verify context boosts `社址` when preceded by `打开`
        let withContext = eng.query("shezhi", contextText: "打开")
        #expect(withContext.candidates.first?.text == "社址")
    }

    @Test("Non-Pinyin English words surface automatically as raw Latin #1 candidate")
    func nonPinyinEnglishWordsSurfaceAsCandidateOne() {
        for word in ["github", "react", "swift", "xcode", "docker", "iphone"] {
            let res = engine.query(word)
            #expect(res.candidates.first?.text == word, "Expected \(word) as candidate #1")
            #expect(res.candidates.first?.isRawLatin == true)
        }
    }

    @Test("Pinning custom word forces it to #1 and disabling memory ignores learned boosts")
    func pinningAndMemoryToggle() {
        let lex = PinyinLexicon(userDictURL: nil, persistToDisk: false)
        lex.loadFromTSV("kai wen\t开文\t180000\n")
        lex.addCustomWord(pinyin: "kai wen", text: "凯文", isPinned: true)
        let eng = PinyinEngine(lexicon: lex)

        #expect(eng.query("kaiwen", useMemory: true).candidates.first?.text == "凯文")
        #expect(eng.query("kaiwen", useMemory: false).candidates.first?.text == "开文")
    }
}
