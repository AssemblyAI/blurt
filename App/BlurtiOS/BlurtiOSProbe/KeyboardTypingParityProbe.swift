import XCTest

/// Side-by-side manual testing probe comparing stock Apple keyboard vs Blurt keyboard
/// across autocorrect, capitalization, punctuation, Return, suggestion taps, double-space,
/// contractions, slang, typos, page switching, and full sentences.
@MainActor
final class KeyboardTypingParityProbe: XCTestCase {
  // MARK: - 1. Sentences, Return, Auto-Caps, Double-Space, Punctuation, Page Switching

  func testSentenceMechanics() {
    continueAfterFailure = false
    let scenarios = sentenceCapScenarios() + punctuationAndReturnScenarios() + shiftAndPageScenarios()
    KeyboardParityDriver.compareScenarios(scenarios, sentences: true, multiline: true)
  }

  private func sentenceCapScenarios() -> [KeyboardParityDriver.Scenario] {
    typealias Scenario = KeyboardParityDriver.Scenario
    return [
      Scenario("empty-cap", [.type("hello")]),
      Scenario("period-space-cap", [.type("hello."), .space, .type("world")]),
      Scenario("excl-space-cap", [.type("hi!"), .space, .type("there")]),
      Scenario("quest-space-cap", [.type("why?"), .space, .type("because")]),
      Scenario("return-cap", [.type("hello"), .returnKey, .type("world")]),
      Scenario("quote-start-cap", [.type("\"hello")]),
      Scenario("paren-start-cap", [.type("(hello")]),
      Scenario("period-quote-space-cap", [.type("hi.\""), .space, .type("next")]),
      Scenario("excl-paren-space-cap", [.type("hi!)"), .space, .type("next")]),
      Scenario("ellipsis-space-cap", [.type("wait..."), .space, .type("now")]),
      Scenario("mid-sentence-quote", [.type("she said \"hello")]),
      Scenario("double-space", [.type("hello"), .doubleSpace, .type("world")]),
      Scenario("double-space-after-typo", [.type("teh"), .doubleSpace, .type("world")]),
      Scenario("double-space-then-backspace", [.type("hello"), .doubleSpace, .backspace]),
      Scenario("double-space-after-paren", [.type("test)"), .doubleSpace, .type("next")]),
      Scenario("double-space-after-quote", [.type("test\""), .doubleSpace, .type("next")]),
      Scenario("double-space-after-digit", [.type("123"), .doubleSpace, .type("next")]),
      Scenario("double-space-after-question", [.type("why?"), .doubleSpace, .type("next")]),
      Scenario("slow-two-spaces", [.type("hello"), .space, .pause(0.6), .space]),
    ]
  }

  private func punctuationAndReturnScenarios() -> [KeyboardParityDriver.Scenario] {
    typealias Scenario = KeyboardParityDriver.Scenario
    return [
      Scenario("return-typo-teh", [.type("teh"), .returnKey]),
      Scenario("return-contraction-dont", [.type("dont"), .returnKey]),
      Scenario("return-contraction-im", [.type("im"), .returnKey]),
      Scenario("return-typo-recieve", [.type("recieve"), .returnKey]),
      Scenario("return-pronoun-i", [.type("and i"), .returnKey]),
      Scenario("return-typo-then-word", [.type("teh"), .returnKey, .type("world")]),
      Scenario("double-hyphen", [.type("wait--no")]),
      Scenario("spaced-double-hyphen", [.type("hello -- world")]),
      Scenario("triple-dot", [.type("wait...")]),
      Scenario("manual-i-m", [.type("and i'm"), .space]),
      Scenario("manual-i-ll", [.type("and i'll"), .space]),
      Scenario("manual-i-ve", [.type("and i've"), .space]),
      Scenario("manual-i-d", [.type("and i'd"), .space]),
      Scenario("pronoun-i-period", [.type("and i.")]),
      Scenario("pronoun-i-comma", [.type("and i,")]),
      Scenario("pronoun-i-question", [.type("and i?")]),
      Scenario("punct-period", [.type("teh.")]),
      Scenario("punct-comma", [.type("teh,")]),
      Scenario("punct-excl", [.type("teh!")]),
      Scenario("punct-quest", [.type("teh?")]),
      Scenario("punct-colon", [.type("teh:")]),
      Scenario("punct-semi", [.type("teh;")]),
      Scenario("punct-rparen", [.type("teh)")]),
      Scenario("punct-quote", [.type("teh\"")]),
      Scenario("punct-hyphen", [.type("teh-")]),
      Scenario("punct-dont-period", [.type("dont.")]),
      Scenario("punct-dont-comma", [.type("dont,")]),
      Scenario("punct-dont-quest", [.type("dont?")]),
    ]
  }

  private func shiftAndPageScenarios() -> [KeyboardParityDriver.Scenario] {
    typealias Scenario = KeyboardParityDriver.Scenario
    return [
      Scenario("page-after-period", [.type("hello"), .numeric, .type(".")], reportPage: true),
      Scenario("page-after-comma", [.type("hello"), .numeric, .type(",")], reportPage: true),
      Scenario("page-after-excl", [.type("hello"), .numeric, .type("!")], reportPage: true),
      Scenario("page-after-quest", [.type("hello"), .numeric, .type("?")], reportPage: true),
      Scenario("page-after-apostrophe-letter", [.type("don"), .numeric, .type("'")], reportPage: true),
      Scenario("page-after-apostrophe-empty", [.numeric, .type("'")], reportPage: true),
      Scenario("page-after-digit-space", [.numeric, .type("5"), .space], reportPage: true),
      Scenario("shift-cancel-start", [.shift, .type("hello")]),
      Scenario("caps-lock-from-start", [.doubleShift, .type("hello")]),
      Scenario("caps-lock-typo-teh", [.doubleShift, .type("teh"), .space]),
      Scenario("caps-lock-contraction-dont", [.doubleShift, .type("dont"), .space]),
      Scenario("caps-lock-typo-recieve", [.doubleShift, .type("recieve"), .space]),
      Scenario("caps-lock-acronym-omg", [.doubleShift, .type("omg"), .space]),
      Scenario("sentence-cap-teh", [.type("teh"), .space]),
      Scenario("sentence-cap-dont", [.type("dont"), .space]),
      Scenario("sentence-cap-recieve", [.type("recieve"), .space]),
      Scenario("sentence-cap-wierd", [.type("wierd"), .space]),
      Scenario("mid-sentence-cap-name", [.type("i met "), .shift, .type("kroman"), .space]),
      Scenario("mid-sentence-cap-teh", [.type("i met "), .shift, .type("teh"), .space]),
    ]
  }

  // MARK: - 2. Suggestion Bar Taps & Undo / Backspace

  func testSuggestionInteractions() {
    continueAfterFailure = false
    typealias Scenario = KeyboardParityDriver.Scenario
    let scenarios: [Scenario] = [
      Scenario("tap-then-period", [.type("hel"), .tapMiddleSuggestion, .type(".")]),
      Scenario("tap-then-comma", [.type("hel"), .tapMiddleSuggestion, .type(",")]),
      Scenario("tap-then-excl", [.type("hel"), .tapMiddleSuggestion, .type("!")]),
      Scenario("tap-then-quest", [.type("hel"), .tapMiddleSuggestion, .type("?")]),
      Scenario("tap-then-colon", [.type("hel"), .tapMiddleSuggestion, .type(":")]),
      Scenario("tap-then-rparen", [.type("hel"), .tapMiddleSuggestion, .type(")")]),
      Scenario("tap-then-quote", [.type("hel"), .tapMiddleSuggestion, .type("\"")]),
      Scenario("tap-then-hyphen", [.type("hel"), .tapMiddleSuggestion, .type("-")]),
      Scenario("tap-then-space", [.type("hel"), .tapMiddleSuggestion, .space]),
      Scenario("tap-then-return", [.type("hel"), .tapMiddleSuggestion, .returnKey]),
      Scenario("tap-then-backspace", [.type("hel"), .tapMiddleSuggestion, .backspace]),
      Scenario("tap-then-word", [.type("hel"), .tapMiddleSuggestion, .type("world")]),
      Scenario("autocorrect-double-backspace", [.type("tge"), .space, .backspace, .backspace]),
      Scenario("autocorrect-period-backspace", [.type("tge."), .backspace]),
      Scenario("backspace-before-space", [.type("hell"), .backspace, .space]),
      Scenario("autocorrect-space-back-retype", [.type("tge"), .space, .backspace, .type("e"), .space]),
    ]
    KeyboardParityDriver.compareScenarios(scenarios, sentences: true, multiline: true)
  }

  // MARK: - 3. Contractions, Slang, Typos & Conversations

  func testContractionsMatrix() {
    continueAfterFailure = false
    let samples = [
      "im", "id", "ive", "ill", "its", "were", "well", "wed", "hell", "shell", "lets", "shed",
      "dont", "cant", "wont", "isnt", "arent", "wasnt", "werent", "didnt", "doesnt",
      "hasnt", "havent", "hadnt", "couldnt", "wouldnt", "shouldnt", "mustnt",
      "youre", "youve", "youll", "youd", "theyre", "theyve", "theyll", "theyd", "weve",
      "thats", "whats", "whos", "heres", "theres", "wheres", "hows", "whens", "whys",
      "hes", "shes", "itll", "thatll", "wholl", "therell", "itd", "thatd", "whod", "whered",
      "howd", "thered", "whatve", "whove", "couldve", "wouldve", "shouldve", "mightve", "mustve",
      "aint", "yall", "oclock", "maam", "neednt", "shant", "whatre", "howre",
      "I think its", "My dog lost its", "I think ill", "I feel ill",
      "I know were", "We were", "I think well", "It works well",
      "I think wed", "We got wed", "I think hell", "What the hell",
      "I think shell", "A sea shell", "I think id", "Show your id",
      "I think lets", "He lets", "I think shed", "In the shed",
      "I think hes", "I think shes", "I think youd", "I think theyd",
      "I wonder hows", "I wonder whod", "I wonder whered", "I think itll",
    ]
    KeyboardParityDriver.compareSpaceSamples(samples)
  }

  func testSlangAndChatWords() {
    continueAfterFailure = false
    let samples = [
      "lol", "lmao", "btw", "idk", "tbh", "imo", "ngl", "omg", "brb", "lmk", "fyi", "asap",
      "ok", "okay", "yeah", "yep", "nope", "gonna", "wanna", "gotta", "kinda", "sorta",
      "haha", "hehe", "yay", "ugh", "meh", "hmm", "umm", "nah", "yup", "pls", "plz", "thx",
      "smh", "rn", "fr", "prolly", "dm", "tldr", "irl", "bff", "fomo", "wifi", "app", "apps",
      "email", "emoji", "podcast", "meme", "vibe", "selfie", "brunch", "goat",
    ]
    KeyboardParityDriver.compareSpaceSamples(samples)
  }

  func testCommonTyposAndJoinedWords() {
    continueAfterFailure = false
    let samples = [
      "wierd", "concious", "definately", "seperate", "recieve", "tommorow",
      "becuase", "beacuse", "becasue", "freind", "beleive", "goverment", "enviroment",
      "restaraunt", "adress", "calender", "necesary", "accomodate", "begining",
      "diffrent", "intersting", "probly", "thabks", "woudl", "shoudl", "coudl",
      "ahve", "waht", "taht", "jsut", "knwo", "abotu", "peopel", "shcool", "fmaily",
      "somethign", "doign", "goign", "comign", "thier", "tehre", "whcih",
      "wirh", "liek", "todya", "mornign", "sory", "plase", "thnaks", "awseome",
      "probelm", "mesage", "keybaord", "setings", "cancle", "serach", "exmaple", "meeitng",
      "inthe", "ofthe", "tothe", "onthe", "forthe", "andthe",
      "dontknow", "thankyou", "goodmorning", "goodnight", "seeyou",
      "goingto", "wantto", "haveto", "needto", "alot", "atleast",
      "ofcourse", "rightnow", "nevermind", "howareyou", "whatsup",
      "mybad", "noproblem", "soundsgood", "onmyway", "letmeknow",
    ]
    KeyboardParityDriver.compareSpaceSamples(samples)
  }

  func testConversationalSentences() {
    continueAfterFailure = false
    let sentences = [
      "hey hows it going? im running 5 mins late, sorry!",
      "dont worry about it, ill meet you there at 3.",
      "we went form teh store to grab coffe and bagels.",
      "can you send me teh link when you get a chance? thanks!",
      "thats wierd, i definately thought we fixed that tommorow.",
      "were going to teh beach, its going to be awesome!",
      "well see what happens, i cant wait to hear abotu it.",
      "sorry i missed your call! ill call you back in 10 mins.",
    ]
    let scenarios = sentences.enumerated().map { idx, text in
      KeyboardParityDriver.Scenario("chat-\(idx)", [.type(text)])
    }
    KeyboardParityDriver.compareScenarios(scenarios, sentences: true, multiline: true)
  }

  func testSuggestionBoundaries() {
    continueAfterFailure = false
    typealias Scenario = KeyboardParityDriver.Scenario
    let scenarios: [Scenario] = [
      Scenario("caps-typo", [.doubleShift, .type("teh"), .space]),
      Scenario("caps-contraction", [.doubleShift, .type("dont"), .space]),
      Scenario("caps-completion", [.doubleShift, .type("hel"), .tapMiddleSuggestion]),
      Scenario("caps-first-letter", [.doubleShift, .type("h"), .tapMiddleSuggestion]),
      Scenario("tap-then-apostrophe", [.type("hel"), .tapMiddleSuggestion, .type("'")]),
      Scenario("double-space-single-quote", [.doubleSpace, .type("w")], prefix: "‘Hi’"),
      Scenario("double-space-bracket", [.doubleSpace, .type("w")], prefix: "[Hi]"),
      Scenario("double-space-emoji", [.doubleSpace, .type("w")], prefix: "🤝"),
      Scenario("double-space-percent", [.doubleSpace, .type("w")], prefix: "100%"),
      Scenario("double-space-heart", [.doubleSpace, .type("w")], prefix: "❤️"),
      Scenario("double-space-brace", [.doubleSpace, .type("w")], prefix: "{Hi}"),
      Scenario("double-space-period", [.doubleSpace, .type("w")], prefix: "Hi."),
      Scenario("double-space-comma", [.doubleSpace, .type("w")], prefix: "Hi,"),
      Scenario("paren-mid", [.type("hi (dont"), .space]),
      Scenario("quote-mid", [.type("hi \"dont"), .space]),
      Scenario("quote-single-mid", [.type("hi 'dont"), .space]),
      Scenario("dash-mid", [.type("hi--dont"), .space]),
    ]
    KeyboardParityDriver.compareScenarios(scenarios, sentences: true, multiline: true)
  }

  func testAutocorrectWinsMechanics() {
    continueAfterFailure = false
    typealias Scenario = KeyboardParityDriver.Scenario
    let scenarios: [Scenario] = [
      // Slash separator & word boundary
      Scenario("slash-before", [.type("adn/or")]),
      Scenario("slash-after", [.type("and/teh"), .space]),
      // Session rejection memory (keep quoted, and undo via Backspace)
      Scenario("reject-quoted-repeat", [.type("doign"), .tapLeftSuggestion, .type("doign"), .space]),
      Scenario(
        "reject-undo-repeat",
        [.type("doign"), .space, .backspace, .tapLeftSuggestion, .space, .type("doign"), .space]
      ),
      // Text replacement shortcut (system built-in omw -> On my way!)
      Scenario("shortcut-omw-space", [.type("omw"), .space]),
      Scenario("shortcut-omw-period", [.type("omw.")]),
      // Controls verified to already match stock iOS 26.5
      Scenario("caps-recieve", [.doubleShift, .type("recieve"), .space]),
      Scenario("backspace-becuasee", [.type("becuasee"), .backspace, .space]),
      Scenario("merge-everything", [.type("every thing"), .space]),
    ]
    KeyboardParityDriver.compareScenarios(scenarios, sentences: false, multiline: true)

    let sentenceStart: [Scenario] = [
      Scenario("sentence-start-iphone", [.type("iphone"), .space]),
      Scenario("sentence-start-fiance", [.type("fiance"), .space]),
      Scenario("sentence-start-omw", [.type("omw"), .space]),
    ]
    KeyboardParityDriver.compareScenarios(sentenceStart, sentences: true, multiline: false)
  }

  func testAutocorrectWinsVocabularyAndFields() {
    continueAfterFailure = false
    let words = [
      "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
      "january", "february", "april", "june", "july", "september", "october", "november", "december",
      "christmas", "halloween", "thanksgiving",
      "iphone", "ipad", "ios", "macos", "youtube", "github",
      "cafe", "naive", "fiance", "fiancee", "cliche", "entree", "jalapeno", "saute", "pinata",
    ]
    KeyboardParityDriver.compareSpaceSamples(words)
  }

  func testStockCanonicalAndContractions() {
    continueAfterFailure = false
    let samples = [
      // Item 1: new contractions & possessives
      "whatre", "howre", "wherere", "whyd", "whenll", "todays", "everyones", "someones", "nobodys",
      "tomorrows", "yesterdays",
      // Item 3: languages, places, brands, acronyms, accents
      "english", "spanish", "japanese", "california", "london", "tokyo", "brooklyn",
      "imac", "airpods", "macbook", "facetime", "imessage", "linkedin", "whatsapp", "mcdonalds",
      "wifi", "usa", "touche", "souffle", "acai",
      // Controls stock leaves lowercase/untouched
      "manhattan", "google", "uber", "helllllo", "sooooo",
    ]
    KeyboardParityDriver.compareSpaceSamples(samples)
  }
}

extension KeyboardTypingParityProbe {
  func testProperNounsAndMechanicsParity() {
    continueAfterFailure = false
    typealias Scenario = KeyboardParityDriver.Scenario
    let mechanics: [Scenario] = [
      Scenario("abbr-eg", [.type("e.g."), .space, .type("this")]),
      Scenario("abbr-vs", [.type("vs."), .space, .type("that")]),
      Scenario("abbr-etc", [.type("etc."), .space, .type("and")]),
      Scenario("dspace-after-ellipsis", [.type("wait..."), .doubleSpace, .type("now")]),
      Scenario("dspace-after-emdash", [.type("wait--"), .doubleSpace, .type("now")]),
      Scenario("auto-period-back", [.type("teh."), .backspace]),
      Scenario("auto-return-back", [.type("teh"), .returnKey, .backspace]),
    ]
    KeyboardParityDriver.compareScenarios(mechanics, sentences: true, multiline: true)

    let phrases: [Scenario] = [
      "new york", "los angeles", "san francisco", "united states", "wall street",
      "white house", "harry potter", "tim cook", "trader joes",
      "alex", "france", "alaska", "atlanta", "thanksgiving", "google", "chatgpt",
      "alexs", "wendys", "lowes", "apple", "may", "china", "slack",
    ].map { Scenario($0, [.type($0), .space]) }
    KeyboardParityDriver.compareScenarios(phrases, sentences: false, multiline: true)
  }
}
