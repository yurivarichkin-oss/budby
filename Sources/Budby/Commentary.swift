import Foundation

/// Що сказати: привітання, прощання й короткі коментарі до дій користувача.
enum Phrases {
    /// Привітання при запуску — залежно від часу доби.
    static func greeting(_ date: Date = Date()) -> String {
        if AppLanguage.isEnglish { return EnglishPhrases.greeting(date) }
        let h = Calendar.current.component(.hour, from: date)
        let byTime: [String] = switch h {
        case 5..<12: ["доброго ранку!", "ранок! кава вже є?", "о, ранковий вайб", "прокидаємось разом?"]
        case 12..<18: ["добрий день!", "денний плейлист?", "о, ти повернувся!", "що качаємо вдень?"]
        case 18..<23: ["добрий вечір!", "вечірній вайб?", "нарешті вечір 🎧", "розслабимось?"]
        default: ["не спиться?", "нічна сесія 🌙", "тихенько, всі сплять…", "о, нічний слухач!"]
        }
        let any = ["привіт!", "о, ти тут!", "привіт-привіт!", "погнали?", "я скучив", "готовий качати!",
                   "знову разом 🎶", "що слухаємо?", "хей!", "я на зв'язку"]
        return (byTime + byTime + any).randomElement()!   // частіше — під час доби
    }

    static var farewells: [String] { AppLanguage.isEnglish ? EnglishPhrases.farewells : ukFarewells }
    private static let ukFarewells = ["бувай!", "до зустрічі!", "піду подрімаю", "не забувай про мене",
                            "до скорого 👋", "вимикаюсь…", "було класно!"]

    /// Події, які робот інколи коментує.
    enum Event {
        case like, unlike, quickSkip, shuffleOn, shuffleOff, repeatOne, repeatAll
        case louder, quieter, offline, settings, search, connected, moodPicked(MixMood), smartVolumeOn, pausedAtClimax
        case sleepTimer, goodNight
        case repeatToday(Int), habit(String, String), friday, welcomeBack, weeklyReady, morning
        case updateAvailable(String)
    }

    static func line(for e: Event) -> String {
        if AppLanguage.isEnglish { return EnglishPhrases.line(for: e) }
        let options: [String] = switch e {
        case .like: ["о, гарний вибір!", "і мені заходить ❤", "в колекцію!", "знав, що сподобається", "запам'ятав 😉"]
        case .unlike: ["ну гаразд", "прибрав", "не всі хіти вічні", "окей, без нього"]
        case .quickSkip: ["не те?", "ок, далі", "наступний!", "шукаємо кращий", "не зайшло, буває"]
        case .shuffleOn: ["рандом!", "хай вирішить доля", "перемішав 🎲", "сюрпризи!"]
        case .shuffleOff: ["по порядку", "як задумано"]
        case .repeatOne: ["ще раз? я теж", "на повтор!", "цей трек того вартий"]
        case .repeatAll: ["по колу 🔁", "не зупиняємось"]
        case .louder: ["оце вже розмова!", "голосніше!", "качає!", "сусіди почують 😅"]
        case .quieter: ["ш-ш-ш…", "тихенько", "фоном — теж добре"]
        case .offline: ["беру в дорогу 🎒", "збережу", "буде й без інтернету"]
        case .settings: ["налаштовуємо?", "покрутимо гайки 🔧", "щось змінимо?"]
        case .search: ["що шукаємо?", "зараз знайдемо", "диктуй 🔎"]
        case .connected: ["о, твоя музика!", "бачу твою бібліотеку", "тепер ми в темі"]
        case .moodPicked(let m):
            switch m {
            case .energy: ["енергію? тримай!", "запалимо!", "буде драйв"]
            case .calm: ["спокій… так", "видихаємо", "м'якенько"]
            case .fun: ["кайф! погнали", "буде весело", "вечірка!"]
            case .focus: ["фокус. я тихо", "працюємо", "без зайвого"]
            case .sad: ["буває… я поруч", "посумуємо разом", "тихо й щиро"]
            }
        case .smartVolumeOn: ["кульмінації — на максимум", "відчуєш момент"]
        case .repeatToday(let n): ["\(n)-й раз за день — любов?", "знову він? розумію", "\(n) рази сьогодні! хіт", "цей трек тобі явно в серці"]
        case .habit(let part, let genre): ["знову твій \(part) \(genre.lowercased())", "о, \(part) \(genre.lowercased()) — класика", "впізнаю твій \(part) вайб"]
        case .friday: ["вихідні!", "п'ятниця! качаємо?", "нарешті п'ятниця", "тиждень позаду — музику!"]
        case .welcomeBack: ["о, ти повернувся!", "я тут чекав", "з поверненням!", "скучив уже"]
        case .weeklyReady: ["твій тиждень у музиці готовий — ⚙️ → Budby", "глянь підсумок тижня в налаштуваннях"]
        case .morning: ["бадьорого ранку!", "ранок — музика — кава", "прокидаємось!"]
        case .updateAvailable(let v): ["є оновлення \(v)! ⚙️ → Budby", "вийшла версія \(v) — оновимось?", "у мене новенька версія \(v)"]
        case .sleepTimer: ["добре, приспатиму музику", "заколисаю тебе", "засинаємо разом?", "тихенько вимкну"]
        case .goodNight: ["надобраніч", "солодких снів", "спи, я теж", "бувай до ранку", "тсс… сплю"]
        case .pausedAtClimax: ["ей!", "на самому піку?!", "серйозно?!", "аррр!", "ну навіщо?!", "це ж найкраще місце!"]
        }
        return options.randomElement()!
    }
}


/// Репліки робота англійською — свої, живі варіанти, а не дослівний переклад.
enum EnglishPhrases {
    static func greeting(_ date: Date) -> String {
        let byTime: [String] = switch Calendar.current.component(.hour, from: date) {
        case 5..<12: ["good morning!", "morning! coffee yet?", "morning vibes", "waking up together?"]
        case 12..<18: ["good afternoon!", "afternoon playlist?", "oh, you're back!", "what are we playing today?"]
        case 18..<23: ["good evening!", "evening vibes?", "finally, evening", "time to unwind?"]
        default: ["can't sleep?", "night session", "shh, everyone's asleep…", "a night listener!"]
        }
        let any = ["hi!", "oh, you're here!", "hey hey!", "let's go?", "missed you", "ready to groove!",
                   "together again", "what are we listening to?", "hey!", "I'm here"]
        return (byTime + byTime + any).randomElement()!
    }

    static let farewells = ["bye!", "see you!", "going for a nap", "don't forget me", "see you soon", "powering down…", "that was fun!"]

    static func line(for e: Phrases.Event) -> String {
        let options: [String] = switch e {
        case .like: ["oh, great pick!", "I like it too", "into the collection!", "knew you'd like it", "noted"]
        case .unlike: ["alright", "removed", "not every hit lasts", "okay, without it"]
        case .quickSkip: ["not this one?", "okay, next", "next!", "let's find a better one", "didn't click, happens"]
        case .shuffleOn: ["shuffle!", "let fate decide", "mixed it up", "surprises!"]
        case .shuffleOff: ["in order", "as intended"]
        case .repeatOne: ["again? me too", "on repeat!", "this one's worth it"]
        case .repeatAll: ["round and round", "no stopping"]
        case .louder: ["now we're talking!", "louder!", "it slaps!", "the neighbors will hear"]
        case .quieter: ["shh…", "nice and quiet", "background is fine too"]
        case .offline: ["packing it for the road", "saved", "it'll play without internet"]
        case .settings: ["tweaking things?", "let's adjust", "changing something?"]
        case .search: ["what are we looking for?", "let's find it", "go on"]
        case .connected: ["oh, your music!", "I see your library", "now we're in sync"]
        case .moodPicked(let m):
            switch m {
            case .energy: ["energy? here you go!", "let's fire it up!", "drive incoming"]
            case .calm: ["calm… yes", "deep breath", "nice and soft"]
            case .fun: ["vibe! let's go", "this'll be fun", "party!"]
            case .focus: ["focus. I'll be quiet", "let's work", "no distractions"]
            case .sad: ["it happens… I'm here", "let's be sad together", "quiet and honest"]
            }
        case .smartVolumeOn: ["climaxes at full power", "you'll feel the moment"]
        case .pausedAtClimax: ["hey!", "right at the peak?!", "seriously?!", "argh!", "why?!", "that was the best part!"]
        case .updateAvailable(let v): ["update \(v) is out! ⚙️ → Budby", "version \(v) is here — update?", "I've got a new version, \(v)"]
        case .sleepTimer: ["okay, I'll lull the music", "I'll rock you to sleep", "falling asleep together?", "I'll turn it off softly"]
        case .goodNight: ["good night", "sweet dreams", "sleep, me too", "see you in the morning", "shh… sleeping"]
        case .repeatToday(let n): ["\(n) times today — love?", "this one again? I get it", "\(n) plays today! a hit", "this track is clearly in your heart"]
        case .habit(let part, let genre):
            ["your \(englishPart(part)) \(genre.lowercased()) again", "ah, \(englishPart(part)) \(genre.lowercased()) — a classic",
             "I know your \(englishPart(part)) vibe"]
        case .friday: ["weekend!", "Friday! let's groove?", "finally Friday", "week's done — music!"]
        case .welcomeBack: ["oh, you're back!", "I was waiting", "welcome back!", "missed you already"]
        case .weeklyReady: ["your week in music is ready — ⚙️ → Budby", "check your weekly summary in settings"]
        case .morning: ["have an energetic morning!", "morning — music — coffee", "rise and shine!"]
        }
        return options.randomElement()!
    }

    private static func englishPart(_ uk: String) -> String {
        switch uk { case "ранковий": "morning"; case "денний": "afternoon"; case "вечірній": "evening"; default: "late-night" }
    }
}
