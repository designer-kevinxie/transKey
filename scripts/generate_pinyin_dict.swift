#!/usr/bin/env swift
import Foundation
import CoreFoundation

// Generates Sources/TransKeyCore/Resources/pinyin_lexicon.tsv
// Combines MIT-licensed jieba corpus frequencies (when /tmp/jieba_dict.txt is present)
// with curated modern everyday/tech/travel phrases and polyphone overrides.
// Format: pinyin_with_spaces<TAB>hanzi<TAB>weight

func toPinyin(_ str: String) -> String {
    let mutable = NSMutableString(string: str) as CFMutableString
    CFStringTransform(mutable, nil, kCFStringTransformMandarinLatin, false)
    CFStringTransform(mutable, nil, kCFStringTransformStripCombiningMarks, false)
    let raw = (mutable as String).lowercased()
    let cleaned = raw
        .replacingOccurrences(of: "ü", with: "v")
        .replacingOccurrences(of: "u:", with: "v")
    let parts = cleaned.split { !$0.isLetter }.map(String.init)
    return parts.joined(separator: " ")
}

func isPureHanzi(_ s: String) -> Bool {
    guard !s.isEmpty else { return false }
    for scalar in s.unicodeScalars {
        if !(0x4E00...0x9FA5).contains(scalar.value) {
            return false
        }
    }
    return true
}

// High-accuracy polyphone single-character overrides (everyday readings first)
let polyphoneOverrides: [(String, String, Int)] = [
    ("de", "的", 200000), ("de", "得", 110000), ("de", "地", 105000),
    ("di", "地", 100000), ("di", "第", 92000), ("di", "低", 65000), ("di", "底", 62000), ("di", "弟", 52000), ("di", "递", 48000), ("di", "滴", 42000),
    ("le", "了", 195000), ("le", "乐", 68000),
    ("yue", "月", 98000), ("yue", "越", 78000), ("yue", "约", 72000), ("yue", "乐", 62000), ("yue", "阅", 52000),
    ("wo", "我", 198000), ("ni", "你", 190000), ("nin", "您", 110000),
    ("ta", "他", 180000), ("ta", "她", 165000), ("ta", "它", 150000),
    ("shi", "是", 196000), ("shi", "时", 130000), ("shi", "事", 125000), ("shi", "十", 105000), ("shi", "实", 98000), ("shi", "使", 92000), ("shi", "市", 90000), ("shi", "世", 88000), ("shi", "试", 84000), ("shi", "师", 82000), ("shi", "视", 80000), ("shi", "室", 78000), ("shi", "式", 76000), ("shi", "识", 74000), ("shi", "适", 72000), ("shi", "示", 70000),
    ("bu", "不", 192000), ("bu", "部", 102000), ("bu", "步", 82000), ("bu", "补", 68000), ("bu", "布", 66000),
    ("yi", "一", 194000), ("yi", "以", 138000), ("yi", "已", 118000), ("yi", "意", 112000), ("yi", "义", 88000), ("yi", "议", 86000), ("yi", "译", 84000), ("yi", "易", 76000), ("yi", "移", 74000), ("yi", "医", 74000), ("yi", "衣", 70000),
    ("zai", "在", 190000), ("zai", "再", 118000), ("zai", "载", 64000),
    ("you", "有", 188000), ("you", "又", 124000), ("you", "由", 98000), ("you", "友", 88000), ("you", "游", 84000), ("you", "优", 82000), ("you", "右", 78000), ("you", "邮", 76000),
    ("zhe", "这", 186000), ("zhe", "着", 126000), ("zhe", "者", 108000), ("zhe", "折", 62000),
    ("zhao", "找", 112000), ("zhao", "照", 88000), ("zhao", "着", 76000), ("zhao", "招", 66000),
    ("he", "和", 178000), ("he", "合", 102000), ("he", "喝", 88000), ("he", "河", 72000), ("he", "何", 74000), ("he", "核", 68000),
    ("hai", "还", 148000), ("hai", "海", 102000), ("hai", "孩", 90000), ("hai", "害", 72000),
    ("huan", "换", 98000), ("huan", "欢", 94000), ("huan", "环", 88000), ("huan", "还", 82000), ("huan", "缓", 62000),
    ("dou", "都", 156000), ("dou", "豆", 58000), ("dou", "斗", 52000),
    ("du", "度", 106000), ("du", "读", 98000), ("du", "都", 80000), ("du", "独", 76000),
    ("chang", "长", 118000), ("chang", "常", 114000), ("chang", "场", 106000), ("chang", "厂", 72000), ("chang", "唱", 68000), ("chang", "尝", 64000),
    ("zhang", "张", 104000), ("zhang", "长", 98000), ("zhang", "账", 74000), ("zhang", "涨", 72000), ("zhang", "掌", 68000), ("zhang", "章", 68000),
    ("xing", "行", 122000), ("xing", "性", 114000), ("xing", "星", 90000), ("xing", "兴", 86000), ("xing", "型", 84000), ("xing", "形", 82000), ("xing", "醒", 68000), ("xing", "幸", 68000),
    ("hang", "行", 94000), ("hang", "航", 82000), ("hang", "杭", 72000),
    ("zhong", "中", 162000), ("zhong", "重", 116000), ("zhong", "种", 108000), ("zhong", "终", 84000), ("zhong", "钟", 76000), ("zhong", "众", 74000),
    ("chong", "重", 92000), ("chong", "充", 76000), ("chong", "冲", 74000),
    ("jue", "觉", 114000), ("jue", "决", 102000), ("jue", "绝", 82000), ("jue", "角", 68000),
    ("jiao", "叫", 108000), ("jiao", "教", 104000), ("jiao", "交", 100000), ("jiao", "较", 92000), ("jiao", "觉", 88000), ("jiao", "角", 76000), ("jiao", "脚", 72000),
    ("gei", "给", 148000),
    ("mei", "没", 154000), ("mei", "每", 112000), ("mei", "美", 108000), ("mei", "妹", 72000),
    ("hao", "好", 172000), ("hao", "号", 102000),
    ("hui", "会", 168000), ("hui", "回", 128000), ("hui", "汇", 76000), ("hui", "惠", 68000), ("hui", "灰", 64000),
    ("yao", "要", 164000), ("yao", "药", 76000), ("yao", "邀", 68000),
    ("wei", "为", 158000), ("wei", "位", 112000), ("wei", "微", 94000), ("wei", "维", 84000), ("wei", "未", 84000), ("wei", "味", 76000),
    ("kan", "看", 154000),
    ("xiang", "想", 158000), ("xiang", "向", 114000), ("xiang", "相", 110000), ("xiang", "像", 106000), ("xiang", "项", 98000), ("xiang", "响", 84000), ("xiang", "详", 76000), ("xiang", "享", 74000), ("xiang", "香", 74000),
    ("shuo", "说", 160000),
    ("ba", "把", 142000), ("ba", "吧", 126000), ("ba", "八", 98000), ("ba", "爸", 86000),
    ("ma", "吗", 146000), ("ma", "妈", 102000), ("ma", "马", 98000), ("ma", "码", 90000), ("ma", "麻", 72000), ("ma", "嘛", 68000),
    ("ne", "呢", 132000),
    ("na", "那", 160000), ("na", "哪", 118000), ("na", "拿", 108000),
    ("shen", "什", 148000), ("shen", "身", 102000), ("shen", "深", 92000), ("shen", "神", 88000), ("shen", "审", 78000), ("shen", "申", 76000),
    ("me", "么", 152000),
    ("zen", "怎", 128000),
    ("lv", "绿", 88000), ("lv", "旅", 94000), ("lv", "率", 82000), ("lv", "律", 74000), ("lv", "虑", 70000), ("lv", "滤", 64000),
    ("nv", "女", 118000),
    ("shui", "水", 118000), ("shui", "谁", 122000), ("shui", "睡", 92000), ("shui", "税", 70000),
    ("shei", "谁", 126000),
    ("hen", "很", 160000),
    ("zui", "最", 148000),
    ("qu", "去", 162000), ("qu", "区", 96000), ("qu", "取", 92000), ("qu", "趣", 78000),
    ("lai", "来", 168000),
    ("neng", "能", 162000),
    ("ke", "可", 162000), ("ke", "客", 96000), ("ke", "科", 92000), ("ke", "课", 88000), ("ke", "刻", 82000),
    ("jiu", "就", 172000), ("jiu", "九", 92000), ("jiu", "久", 88000), ("jiu", "酒", 84000), ("jiu", "旧", 80000), ("jiu", "究", 74000),
    ("ren", "人", 178000), ("ren", "认", 114000), ("ren", "任", 102000),
    ("da", "大", 164000), ("da", "打", 120000), ("da", "达", 92000), ("da", "答", 88000),
    ("xiao", "小", 154000), ("xiao", "笑", 96000), ("xiao", "效", 92000), ("xiao", "校", 88000), ("xiao", "消", 88000),
    ("ge", "个", 184000), ("ge", "各", 102000), ("ge", "格", 96000), ("ge", "哥", 88000), ("ge", "歌", 84000),
    ("men", "们", 160000), ("men", "门", 120000),
    ("lan", "蓝", 98000), ("lan", "兰", 80000), ("lan", "览", 82000), ("lan", "栏", 80000), ("lan", "懒", 72000), ("lan", "烂", 70000),
    ("hui", "灰", 78000),
    ("zhe", "遮", 64000),
    ("dang", "当", 142000), ("dang", "挡", 88000), ("dang", "档", 92000), ("dang", "党", 90000),
    ("xuan", "选", 126000),
    ("chou", "丑", 74000), ("chou", "抽", 92000), ("chou", "筹", 72000)
]

// High-priority modern phrases (including polyphone fixes & contemporary tech/UI/daily vocabulary)
let modernPhrases: [(String, String?, Int)] = [
    ("你好", "ni hao", 195000), ("您好", "nin hao", 165000), ("谢谢", "xie xie", 190000),
    ("非常感谢", "fei chang gan xie", 165000), ("不好意思", "bu hao yi si", 172000),
    ("对不起", "dui bu qi", 168000), ("没关系", "mei guan xi", 165000), ("没问题", "mei wen ti", 170000),
    ("什么", "shen me", 192000), ("为什么", "wei shen me", 178000), ("什么时候", "shen me shi hou", 172000),
    ("什么意思", "shen me yi si", 168000), ("怎么", "zen me", 186000), ("怎么样", "zen me yang", 172000),
    ("怎么办", "zen me ban", 166000), ("怎么说", "zen me shuo", 166000), ("怎么走", "zen me zou", 160000),
    ("这么", "zhe me", 172000), ("那么", "na me", 172000),
    ("今天", "jin tian", 188000), ("明天", "ming tian", 186000), ("昨天", "zuo tian", 172000),
    ("下午", "xia wu", 178000), ("上午", "shang wu", 172000), ("中午", "zhong wu", 168000), ("晚上", "wan shang", 174000),
    ("三点", "san dian", 164000), ("开会", "kai hui", 178000), ("会议", "hui yi", 176000),
    ("天气", "tian qi", 172000), ("真好", "zhen hao", 164000), ("天气真好", "tian qi zhen hao", 168000),
    ("明天下午", "ming tian xia wu", 174000), ("今天天气真好", "jin tian tian qi zhen hao", 170000),
    ("觉得", "jue de", 178000), ("睡觉", "shui jiao", 166000), ("了解", "liao jie", 166000),
    ("旅游", "lv you", 168000), ("旅行", "lv xing", 168000), ("银行", "yin hang", 160000),
    ("不行", "bu xing", 166000), ("好的", "hao de", 184000), ("可以", "ke yi", 184000),
    ("还是", "hai shi", 178000), ("还没", "hai mei", 168000), ("还没有", "hai mei you", 170000),
    ("音乐", "yin yue", 164000), ("快乐", "kuai le", 166000), ("重要", "zhong yao", 174000),
    ("重构", "chong gou", 160000), ("调整", "tiao zheng", 166000), ("调试", "tiao shi", 164000),
    ("便宜", "pian yi", 162000), ("出差", "chu chai", 162000), ("差不多", "cha bu duo", 164000),
    ("来得及", "lai de ji", 156000), ("来不及", "lai bu ji", 158000), ("着急", "zhao ji", 156000),
    ("翻译", "fan yi", 184000), ("翻译成英语", "fan yi cheng ying yu", 170000),
    ("翻译成英文", "fan yi cheng ying wen", 170000), ("翻译成日语", "fan yi cheng ri yu", 170000),
    ("翻译成日文", "fan yi cheng ri wen", 168000), ("输入法", "shu ru fa", 178000),
    ("候选词", "hou xuan ci", 162000), ("快捷键", "kuai jie jian", 168000),
    ("界面", "jie mian", 172000), ("遮挡", "zhe dang", 160000), ("挡住", "dang zhu", 162000),
    ("蓝色", "lan se", 162000), ("灰色", "hui se", 160000), ("背景", "bei jing", 168000),
    ("复制", "fu zhi", 170000), ("粘贴", "zhan tie", 170000), ("复制粘贴", "fu zhi zhan tie", 168000),
    ("不好用", "bu hao yong", 166000), ("好用", "hao yong", 170000), ("很好用", "hen hao yong", 166000),
    ("太丑了", "tai chou le", 158000), ("看不清", "kan bu qing", 162000),
    ("看不清楚", "kan bu qing chu", 160000), ("不好选", "bu hao xuan", 158000),
    ("大模型", "da mo xing", 168000), ("人工智能", "ren gong zhi neng", 168000),
    ("提示词", "ti shi ci", 160000), ("智能体", "zhi neng ti", 160000),
    ("上线", "shang xian", 168000), ("需求评审", "xu qiu ping shen", 162000),
    ("报错", "bao cuo", 168000), ("接口", "jie kou", 170000), ("部署", "bu shu", 166000),
    ("提交", "ti jiao", 170000), ("合并", "he bing", 164000), ("回滚", "hui gun", 160000),
    ("微信", "wei xin", 172000), ("支付宝", "zhi fu bao", 164000), ("外卖", "wai mai", 162000),
    ("奶茶", "nai cha", 160000), ("咖啡", "ka fei", 168000), ("拉面", "la mian", 160000),
    ("寿司", "shou si", 160000), ("新干线", "xin gan xian", 160000),
    ("东京", "dong jing", 170000), ("大阪", "da ban", 164000), ("京都", "jing du", 164000),
    ("新宿", "xin su", 160000), ("涩谷", "se gu", 158000), ("秋叶原", "qiu ye yuan", 158000),
    ("北海道", "bei hai dao", 160000), ("富士山", "fu shi shan", 158000),
    ("帮我", "bang wo", 178000), ("请帮我", "qing bang wo", 172000),
    ("看一下", "kan yi xia", 172000), ("确认一下", "que ren yi xia", 168000),
    ("发一下", "fa yi xia", 166000), ("改一下", "gai yi xia", 166000),
    ("试一下", "shi yi xia", 168000), ("等一下", "deng yi xia", 170000),
    ("请稍等", "qing shao deng", 166000), ("稍等一下", "shao deng yi xia", 166000)
]

// Common polyphone character fixes when converting jieba words automatically
let wordPinyinCorrections: [String: String] = [
    "什么": "shen me", "为什么": "wei shen me", "怎么": "zen me", "怎么样": "zen me yang",
    "觉得": "jue de", "睡觉": "shui jiao", "音乐": "yin yue", "快乐": "kuai le",
    "银行": "yin hang", "了解": "liao jie", "便宜": "pian yi", "重要": "zhong yao",
    "重新": "chong xin", "重复": "chong fu", "重庆": "chong qing", "出差": "chu chai",
    "差不多": "cha bu duo", "调整": "tiao zheng", "调查": "diao cha", "空调": "kong tiao",
    "还是": "hai shi", "还有": "hai you", "还没": "hai mei", "还要": "hai yao", "还能": "hai neng",
    "还会": "hai hui", "还好": "hai hao", "还在": "hai zai", "还想": "hai xiang", "还是会": "hai shi hui",
    "长大": "zhang da", "成长": "cheng zhang", "校长": "xiao zhang", "家长": "jia zhang",
    "董事长": "dong shi zhang", "市长": "shi zhang", "部长": "bu zhang", "队长": "dui zhang",
    "长度": "chang du", "长期": "chang qi", "长城": "chang cheng", "长时间": "chang shi jian",
    "行业": "hang ye", "航班": "hang ban", "排行": "pai hang", "同行": "tong hang",
    "行为": "xing wei", "行动": "xing dong", "执行": "zhi xing", "运行": "yun xing", "进行": "jin xing",
    "旅游": "lv you", "旅行": "lv xing", "律师": "lv shi", "绿色": "lv se", "效率": "xiao lv",
    "女生": "nv sheng", "女孩": "nv hai", "女人": "nv ren", "女儿": "nv er", "女士": "nv shi",
    "策略": "ce lve", "战略": "zhan lve", "忽略": "hu lve", "省略": "sheng lve",
    "着急": "zhao ji", "睡着": "shui zhao", "找着": "zhao zhao", "看着": "kan zhe", "拿着": "na zhe",
    "带着": "dai zhe", "等着": "deng zhe", "说着": "shuo zhe", "想着": "xiang zhe", "坐着": "zuo zhe",
    "真的": "zhen de", "好的": "hao de", "我的": "wo de", "你的": "ni de", "他的": "ta de",
    "她的": "ta de", "我们的": "wo men de", "是的": "shi de", "有的": "you de", "没有": "mei you",
    "不了": "bu liao", "受不了": "shou bu liao", "不得了": "bu de liao", "为了": "wei le", "除了": "chu le",
    "好了": "hao le", "走了": "zou le", "来了": "lai le", "去了": "qu le", "到了": "dao le", "忘了": "wang le",
    "角色": "jue se", "主角": "zhu jue", "角落": "jiao luo", "角度": "jiao du",
    "会计": "kuai ji", "会议": "hui yi", "机会": "ji hui", "不会": "bu hui", "可以": "ke yi",
    "参与": "can yu", "参加": "can jia", "参考": "can kao", "参数": "can shu",
    "粘贴": "zhan tie", "方便": "fang bian", "随便": "sui bian",
    "都": "dou", "首都": "shou du", "成都": "cheng du", "京都": "jing du", "都市": "du shi"
]

var entries: [String: Int] = [:]

func addEntry(pinyin: String, hanzi: String, weight: Int) {
    guard !pinyin.isEmpty, !hanzi.isEmpty else { return }
    let key = "\(pinyin)\t\(hanzi)"
    if let existing = entries[key] {
        if weight > existing { entries[key] = weight }
    } else {
        entries[key] = weight
    }
}

// 1. Load jieba corpus frequencies (top 26,000 multi-char phrases + all single chars with real frequency)
let jiebaPath = "/tmp/jieba_dict.txt"
var singleCharFreqs: [(String, Int)] = []
var multiCharFreqs: [(String, Int)] = []

if let content = try? String(contentsOfFile: jiebaPath, encoding: .utf8) {
    content.enumerateLines { line, _ in
        let parts = line.split(separator: " ")
        guard parts.count >= 2, let freq = Int(parts[1]) else { return }
        let word = String(parts[0])
        guard isPureHanzi(word) else { return }
        let count = word.count
        if count == 1 {
            singleCharFreqs.append((word, freq))
        } else if count >= 2 && count <= 5 && freq >= 120 {
            multiCharFreqs.append((word, freq))
        }
    }
}

singleCharFreqs.sort { $0.1 > $1.1 }
multiCharFreqs.sort { $0.1 > $1.1 }

// Normalize jieba frequencies smoothly into [1000, 155000] using log scaling
// so high-frequency everyday words dominate while rare words remain reachable.
func scaleWeight(freq: Int, maxFreq: Int, minOut: Double, maxOut: Double) -> Int {
    let lf = log(Double(max(freq, 1)) + 1.0)
    let lm = log(Double(max(maxFreq, 2)) + 1.0)
    let ratio = min(1.0, max(0.0, lf / lm))
    return Int(minOut + ratio * (maxOut - minOut))
}

let maxSingle = singleCharFreqs.first?.1 ?? 1000000
var coveredSingleChars = Set<String>()
for (ch, freq) in singleCharFreqs.prefix(7500) {
    let py = toPinyin(ch)
    if !py.isEmpty && !py.contains(" ") {
        let w = scaleWeight(freq: freq, maxFreq: maxSingle, minOut: 2500, maxOut: 145000)
        addEntry(pinyin: py, hanzi: ch, weight: w)
        coveredSingleChars.insert(ch)
    }
}

let maxMulti = multiCharFreqs.first?.1 ?? 500000
for (word, freq) in multiCharFreqs.prefix(26000) {
    let py = wordPinyinCorrections[word] ?? toPinyin(word)
    let syllables = py.split(separator: " ")
    if syllables.count == word.count && py.allSatisfy({ $0 == " " || ($0.isASCII && $0.isLowercase) }) {
        let w = scaleWeight(freq: freq, maxFreq: maxMulti, minOut: 12000, maxOut: 158000)
        addEntry(pinyin: py, hanzi: word, weight: w)
    }
}

// 2. Apply curated polyphone overrides and modern phrases (highest accuracy)
for (py, hz, w) in polyphoneOverrides {
    addEntry(pinyin: py, hanzi: hz, weight: w)
    coveredSingleChars.insert(hz)
}
for (phrase, explicitPy, w) in modernPhrases {
    let py = explicitPy ?? toPinyin(phrase)
    addEntry(pinyin: py, hanzi: phrase, weight: w)
}

// 3. Ensure every single CJK Unified Ideograph in common range (U+4E00..U+9FA5) is reachable
// at low fallback weight so NO character is ever missing!
for scalarVal in 0x4E00...0x9FA5 {
    guard let scalar = UnicodeScalar(scalarVal) else { continue }
    let s = String(Character(scalar))
    if coveredSingleChars.contains(s) { continue }
    let py = toPinyin(s)
    if !py.isEmpty && !py.contains(" ") && py.allSatisfy({ $0.isASCII && $0.isLowercase }) {
        addEntry(pinyin: py, hanzi: s, weight: 400)
    }
}

// Sort deterministically
let sorted = entries.map { (key, weight) -> (String, String, Int) in
    let parts = key.split(separator: "\t")
    return (String(parts[0]), String(parts[1]), weight)
}.sorted { a, b in
    if a.0 != b.0 { return a.0 < b.0 }
    if a.2 != b.2 { return a.2 > b.2 }
    return a.1 < b.1
}

let outPath = FileManager.default.currentDirectoryPath + "/Sources/TransKeyCore/Resources/pinyin_lexicon.tsv"
try FileManager.default.createDirectory(
    atPath: (outPath as NSString).deletingLastPathComponent,
    withIntermediateDirectories: true
)

var lines: [String] = []
lines.reserveCapacity(sorted.count)
for (py, hz, w) in sorted {
    lines.append("\(py)\t\(hz)\t\(w)")
}

let content = lines.joined(separator: "\n") + "\n"
try content.write(toFile: outPath, atomically: true, encoding: .utf8)
print("Generated \(sorted.count) pinyin entries (\(content.utf8.count / 1024) KB) at \(outPath)")
