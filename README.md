<p align="center"><img src="docs/icon.png" width="128" alt="Budby"></p>

<h1 align="center">Budby</h1>

<p align="center">A tiny robot that lives in your Mac's menu bar and listens to music with you.</p>

<p align="center"><a href="#українською">Українською ↓</a></p>

---

Budby is a menu-bar music companion for macOS. A glowing robot face sits next to the clock. It nods to the beat, gets sad on a minor ballad, headbangs to rock and dozes off when it's quiet. Click it and the head "detaches" into a Liquid Glass panel with a full player.

## Features

**The robot**
- Listens to **system audio**, so it reacts to any player: YouTube in a browser, Spotify, Apple Music or its own player.
- Real-time beat tracking (spectral flux and tempo autocorrelation), key detection (major or minor) and energy. Bluetooth output latency is compensated, so the nod lands on the beat.
- Genre-aware dancing: calm nods for rap, headbangs for rock, bounces for electronic music. Each track gets its own consistent "style".
- Reactions and personality:
  - "whoa?!" on a new track, sulks when you pause, gets angry if you pause right at the climax;
  - follows your cursor and squints suspiciously when you sneak up on it;
  - yawns at night, says "weekend!" on Friday evening;
  - hums along to the lyrics.
- Boot and shutdown animations, greetings that depend on the time of day, and comments on what you do. These appear only sometimes, so it never gets annoying.

**The player**
- **YouTube Music**: your library, likes, playlists and search across the whole catalog. Sign-in is picked up automatically from your browser.
- **Smart volume**: finds the climaxes of every track ahead of time and gently lifts them by up to +3 dB, without clipping.
- **Offline**:
  - a temporary cache with a limit you choose;
  - playlists or single tracks you save yourself;
  - **smart download**, which keeps your likely favorites offline within a limit.
- **"✨ From Budby"**: click the robot and it builds a fresh mix from your history and likes. Thought bubbles let you re-tune it to a mood (Energy, Calm, Vibe, Focus, Sad) with a seamless crossfade.
- **Synced lyrics** (LRCLIB), shuffle and repeat, and a sleep timer that fades out while the robot falls asleep.
- **Local library**: music files on your Mac, found automatically. System sounds, samples and app files are skipped.
- **Remote** for YouTube or YouTube Music in Chrome-family browsers or Safari, and for the Spotify and Apple Music apps.
- **Your week in music**: hours listened, top artists, new discoveries.
- Ukrainian and English, switchable on the fly.
- **Updates itself**: checks GitHub once a day and updates in one click (checksum- and signature-verified). The bundled yt-dlp updates from its official releases.

## Install

1. Download **`Budby-1.0.1.dmg`** from [Releases](../../releases).
2. Open it and **drag Budby onto Applications**.
3. Open Budby from Applications. Budby is free and isn't signed with a paid Apple Developer ID, so the first time macOS says it *can't verify the developer*. That's expected:
   - click **Done** (don't move it to the Bin);
   - open **System Settings → Privacy & Security**, scroll down to *"Budby" was blocked…* and click **Open Anyway**, then confirm with your password or Touch ID;
   - or run it in Terminal once: `xattr -dr com.apple.quarantine /Applications/Budby.app`.
4. The robot wakes up in the menu bar next to the clock and asks where you listen to music.
5. Allow what macOS asks for:
   - **record system audio**: Budby only analyzes it in memory, nothing is recorded;
   - **control your browser**: to see which track is playing.
6. For tracks from Chrome: **View → Developer → Allow JavaScript from Apple Events**.

yt-dlp is bundled, so there's nothing else to install. If you already have a newer `yt-dlp` from Homebrew, Budby uses that.
To uninstall, quit Budby (right-click the robot → Quit) and move it to the Bin. Your data is in `~/Library/Application Support/Budby`.

## Requirements

- macOS 26 or later (Liquid Glass)
- Xcode 26+ or Swift 6 toolchain to build
- To build from source: [yt-dlp](https://github.com/yt-dlp/yt-dlp) (`brew install yt-dlp`); release builds bundle it
- To see the browser track: in Chrome, **View → Developer → Allow JavaScript from Apple Events**

## Build and run

```sh
./scripts/setup_signing.sh   # once: a local signing certificate, so macOS keeps permissions across rebuilds
./scripts/run.sh             # builds build/Budby.app, signs it, launches it and checks it stays alive
./scripts/build_release.sh   # universal release: bundles yt-dlp (checksum-verified) → dist/Budby-<version>.dmg
swift test                   # unit tests: audio analysis, motion, lyrics, localization, habits…
swift scripts/make_icon.swift  # re-render the app icon
```

On first launch macOS asks for permission to record system audio (Budby only analyzes it in memory) and to control your browser (to read the current track).

## Privacy

Everything stays on your Mac: listening history, cache and analysis. Network requests go only to:
- YouTube Music, for the music itself;
- LRCLIB, for lyrics;
- iTunes Search, for a track's genre.

For these lookups Budby sends only the track title and artist. Debug logging is off by default.

## Project layout

```
Sources/Budby/
  FaceView, FaceModel, GrooveMotion, Reactions, Power   the robot: drawing, moods, dancing, scenes
  SystemAudioTap, MusicAnalyzer, KeyDetector, Listener  system audio → beat, key, energy → mood
  AppPlayer, TrackStore, ClimaxAnalyzer, YTDLP          own player, cache/offline, smart volume
  NowPlaying, Spotify*, LocalLibrary*, Lyrics*          other sources, lyrics
  PanelView, PlayerViews, StorageView, Controls         the panel UI and the shared design system
  Commentary, Localization, English                     phrases and translations
Tests/BudbyTests/                                       unit tests
```

## License

[MIT](LICENSE). See [third-party notices](THIRD_PARTY_NOTICES.md). Budby is not affiliated with YouTube, Spotify or Apple.

---

## Українською

**Budby** — маленький робот у рядку меню твого Mac, який слухає музику разом із тобою. Світне обличчя біля годинника киває в такт, сумує на мінорній баладі, хедбенгить під рок і засинає в тиші. Натиснеш на нього, і голова «відлипає» у скляну панель з повноцінним плеєром.

**Робот:**
- слухає системний звук, тож реагує на будь-який плеєр;
- точно визначає біт, тональність і енергію, а кивок потрапляє в долю навіть у Bluetooth-навушниках;
- рухається відповідно до жанру;
- має реакції й характер:
  - «щооо?!» на новий трек, злиться, якщо поставити паузу на кульмінації;
  - стежить за курсором, позіхає вночі;
  - підспівує текст.

**Плеєр:**
- **YouTube Music**: бібліотека, лайки, пошук по всьому каталогу;
- **розумна гучність**: м'яко підсилює кульмінації;
- **офлайн і кеш** із лімітами, розумне завантаження;
- **«✨ Від Budby»**: тицнеш на робота, і він збере добірку під твій смак, а хмаринки дозволять обрати настрій;
- **тексти пісень у такт**, таймер сну, локальна бібліотека, пульт для браузера, Spotify і Музики;
- **підсумок тижня**;
- **мова**: українська й англійська.
- **оновлюється сам**: раз на добу перевіряє GitHub і оновлюється одним натисканням; yt-dlp теж оновлюється сам.

**Встановлення:**
1. Завантаж **`Budby-1.0.1.dmg`** з [Releases](../../releases).
2. Відкрий його й **перетягни Budby у «Програми»**.
3. Запусти Budby з «Програм». Budby безкоштовний і не підписаний платним сертифікатом Apple, тож першого разу macOS скаже, що *не може перевірити розробника*. Так і має бути:
   - натисни **«Готово»** (не переміщуй у Смітник);
   - відкрий **Параметри → Конфіденційність і безпека**, прокрути до *«Budby» заблоковано…* і натисни **«Все одно відкрити»**, потім підтверди паролем або Touch ID;
   - або один раз виконай у Терміналі: `xattr -dr com.apple.quarantine /Applications/Budby.app`.
4. Робот прокинеться в рядку меню біля годинника й спитає, звідки слухаємо музику.
5. Дозволь те, що попросить macOS:
   - **запис аудіо системи**: Budby лише аналізує звук у пам'яті, нічого не записує;
   - **керування браузером**: щоб бачити, який трек грає.
6. Для треків із Chrome: **«Перегляд» → «Для розробників» → «Дозволити JavaScript від подій Apple»**.

yt-dlp уже всередині, нічого додатково ставити не треба. Видалити Budby: правий клік на робота → «Вийти», потім перетягни Budby у Смітник. Дані лежать у `~/Library/Application Support/Budby`.

**Збирання з коду:** `./scripts/setup_signing.sh` (один раз), потім `./scripts/run.sh`. Тести запускаються командою `swift test`. Потрібні macOS 26+ і yt-dlp.

**Приватність:** усе зберігається локально. Назовні йдуть лише запити до YouTube Music, LRCLIB (тексти) та iTunes Search (жанр). Для пошуку тексту й жанру надсилаються лише назва треку і виконавець.

Ліцензія — [MIT](LICENSE).
