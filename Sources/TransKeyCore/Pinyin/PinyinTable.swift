import Foundation

/// Standard Mandarin Hanyu Pinyin syllable table + prefix table + fuzzy expansion rules.
public enum PinyinTable {
    /// Complete set of valid standard Hanyu Pinyin syllables (with ü normalized to v).
    public static let validSyllables: Set<String> = [
        // Zero-initial
        "a", "ai", "an", "ang", "ao",
        "e", "ei", "en", "eng", "er",
        "o", "ou",
        // b
        "ba", "bai", "ban", "bang", "bao", "bei", "ben", "beng", "bi", "bian", "biao", "bie", "bin", "bing", "bo", "bu",
        // p
        "pa", "pai", "pan", "pang", "pao", "pei", "pen", "peng", "pi", "pian", "piao", "pie", "pin", "ping", "po", "pou", "pu",
        // m
        "ma", "mai", "man", "mang", "mao", "me", "mei", "men", "meng", "mi", "mian", "miao", "mie", "min", "ming", "miu", "mo", "mou", "mu",
        // f
        "fa", "fan", "fang", "fei", "fen", "feng", "fo", "fou", "fu",
        // d
        "da", "dai", "dan", "dang", "dao", "de", "dei", "den", "deng", "di", "dia", "dian", "diao", "die", "ding", "diu", "dong", "dou", "du", "duan", "dui", "dun", "duo",
        // t
        "ta", "tai", "tan", "tang", "tao", "te", "teng", "ti", "tian", "tiao", "tie", "ting", "tong", "tou", "tu", "tuan", "tui", "tun", "tuo",
        // n
        "na", "nai", "nan", "nang", "nao", "ne", "nei", "nen", "neng", "ni", "nian", "niang", "niao", "nie", "nin", "ning", "niu", "nong", "nou", "nu", "nuan", "nun", "nuo", "nv", "nve",
        // l
        "la", "lai", "lan", "lang", "lao", "le", "lei", "leng", "li", "lia", "lian", "liang", "liao", "lie", "lin", "ling", "liu", "lo", "long", "lou", "lu", "luan", "lun", "luo", "lv", "lve",
        // g
        "ga", "gai", "gan", "gang", "gao", "ge", "gei", "gen", "geng", "gong", "gou", "gu", "gua", "guai", "guan", "guang", "gui", "gun", "guo",
        // k
        "ka", "kai", "kan", "kang", "kao", "ke", "kei", "ken", "keng", "kong", "kou", "ku", "kua", "kuai", "kuan", "kuang", "kui", "kun", "kuo",
        // h
        "ha", "hai", "han", "hang", "hao", "he", "hei", "hen", "heng", "hm", "hng", "hong", "hou", "hu", "hua", "huai", "huan", "huang", "hui", "hun", "huo",
        // j
        "ji", "jia", "jian", "jiang", "jiao", "jie", "jin", "jing", "jiong", "jiu", "ju", "juan", "jue", "jun",
        // q
        "qi", "qia", "qian", "qiang", "qiao", "qie", "qin", "qing", "qiong", "qiu", "qu", "quan", "que", "qun",
        // x
        "xi", "xia", "xian", "xiang", "xiao", "xie", "xin", "xing", "xiong", "xiu", "xu", "xuan", "xue", "xun",
        // zh
        "zha", "zhai", "zhan", "zhang", "zhao", "zhe", "zhei", "zhen", "zheng", "zhi", "zhong", "zhou", "zhu", "zhua", "zhuai", "zhuan", "zhuang", "zhui", "zhun", "zhuo",
        // ch
        "cha", "chai", "chan", "chang", "chao", "che", "chen", "cheng", "chi", "chong", "chou", "chu", "chua", "chuai", "chuan", "chuang", "chui", "chun", "chuo",
        // sh
        "sha", "shai", "shan", "shang", "shao", "she", "shei", "shen", "sheng", "shi", "shou", "shu", "shua", "shuai", "shuan", "shuang", "shui", "shun", "shuo",
        // r
        "ran", "rang", "rao", "re", "ren", "reng", "ri", "rong", "rou", "ru", "rua", "ruan", "rui", "run", "ruo",
        // z
        "za", "zai", "zan", "zang", "zao", "ze", "zei", "zen", "zeng", "zi", "zong", "zou", "zu", "zuan", "zui", "zun", "zuo",
        // c
        "ca", "cai", "can", "cang", "cao", "ce", "cen", "ceng", "ci", "cong", "cou", "cu", "cuan", "cui", "cun", "cuo",
        // s
        "sa", "sai", "san", "sang", "sao", "se", "sen", "seng", "si", "song", "sou", "su", "suan", "sui", "sun", "suo",
        // y
        "ya", "yan", "yang", "yao", "ye", "yi", "yin", "ying", "yo", "yong", "you", "yu", "yuan", "yue", "yun",
        // w
        "wa", "wai", "wan", "wang", "wei", "wen", "weng", "wo", "wu"
    ]

    /// Valid prefixes of syllables (allows typing incomplete tail syllables like `zh`, `ch`, `sh`, `ni`...).
    public static let validPrefixes: Set<String> = {
        var prefixes = Set<String>()
        for syllable in validSyllables {
            var current = ""
            for ch in syllable {
                current.append(ch)
                prefixes.insert(current)
            }
        }
        return prefixes
    }()

    /// Consonant initials that can act as jianpin (abbreviated pinyin) markers.
    public static let initials: Set<String> = [
        "b", "p", "m", "f", "d", "t", "n", "l",
        "g", "k", "h", "j", "q", "x",
        "zh", "ch", "sh", "r", "z", "c", "s", "y", "w"
    ]

    /// Expands a single syllable using optional Southern/Northern fuzzy Pinyin rules.
    public static func fuzzyVariants(of syllable: String) -> [String] {
        var results: [String] = [syllable]
        func addIfValid(_ s: String) {
            if validSyllables.contains(s) && !results.contains(s) {
                results.append(s)
            }
        }

        // Initial fuzziness: zh<->z, ch<->c, sh<->s, n<->l
        let initialSwaps: [(String, String)] = [
            ("zh", "z"), ("ch", "c"), ("sh", "s"), ("n", "l")
        ]
        var baseSet = [syllable]
        for (a, b) in initialSwaps {
            if syllable.hasPrefix(a) {
                let swapped = b + syllable.dropFirst(a.count)
                addIfValid(swapped)
                baseSet.append(swapped)
            } else if syllable.hasPrefix(b) && !(b == "z" && syllable.hasPrefix("zh")) && !(b == "c" && syllable.hasPrefix("ch")) && !(b == "s" && syllable.hasPrefix("sh")) {
                let swapped = a + syllable.dropFirst(b.count)
                addIfValid(swapped)
                baseSet.append(swapped)
            }
        }

        // Final fuzziness: in<->ing, en<->eng, an<->ang
        let finalSwaps: [(String, String)] = [
            ("ing", "in"), ("eng", "en"), ("ang", "an")
        ]
        for item in baseSet {
            for (a, b) in finalSwaps {
                if item.hasSuffix(a) {
                    addIfValid(String(item.dropLast(a.count)) + b)
                } else if item.hasSuffix(b) {
                    addIfValid(String(item.dropLast(b.count)) + a)
                }
            }
        }

        return results
    }
}
