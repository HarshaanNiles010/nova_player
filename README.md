# Nova Player

A local music player for Android and iPhone, built with Flutter. It plays the music files already on your phone: no accounts, no streaming, no ads.

This is a vibe coded app made for myself. If you want to use the code to make your own player, go for it.

## Features

**Library**
- Finds every song Android has indexed, plus extra folders you add (for example folders with a `.nomedia` file). On Android, the app opens with the songs its last folder scan found and checks those folders again in the background, so new files there show up a few seconds later.
- Search by title, artist or album (words in any order, ignoring case and accents, so "gulu shels" finds "Return To Gulu" by *shels), group by artist, artist then album, album, genre, year or format, sort by title, artist, album, recently added, longest or most played (with a group, the groups follow that order too: the artist you added most recently comes first), and fast-scroll long lists. Settings → Look & feel → Search bar keeps search within reach while you scroll: a banner fixed at the top, a compact floating bar, or scrolling away with the list. The list keeps your place when you come back from another page; if the song changed on Now Playing, it moves to the new one.
- Whole-album files with a CUE sheet (`Album.flac` plus `Album.cue`) show as separate tracks, with the sheet's titles and performers. Each track has its own plays, rating and playlist entries. Put the `.cue` files inside the lyrics folder (Settings → Advanced → Lyrics folder), since Android does not let apps read them elsewhere, then run **Rescan library**.
- Browse by folder.
- Swipe a song left or right to add it to the queue.
- The song that is playing stands out in every list: a tinted row, a bold title and a playing mark on its cover (or before its title in the text-only list).
- The round target button above the mini player smoothly scrolls the song list to the playing song (it says so if a search or filter hides it).
- Album art, with album and artist pages. Tap the artist or album name on Now Playing to open them. Songs are listed album by album in track order; the sort button switches to title order.
- The Albums, Artists and Folders pages have a filter box and the same fast-scroll bar as the track list. Albums can be filtered by album or album artist. They and My Playlists follow Settings → Look & feel → Main page (list, compact or text only), with the same rows as the main page; Grid shows albums, artists and folders as cards.
- Albums play in disc and track order, so post-rock and live albums run on without gaps; songs without a track number follow by title.
- Albums are grouped by their album artist tag, so two artists' "Greatest Hits" stay separate and a compilation stays one album. A song without the tag counts under its own artist. The tag is read on Android 11 and later.
- A song without a genre tag takes the genre most of its artist's other songs have, so fewer land under Unknown genre. Files are not changed; set the rest with **Edit tags**.
- Fix a wrong title, artist, album, album artist or genre with **Edit tags** in a song's menu, or for several selected songs at once (for example, one album artist for a whole album whose tracks disagree). Fields the songs share are filled in; leaving a mixed field empty keeps each song's own. The fix is saved in Nova (and in backups), not written into the files, so other apps keep the old tags and nothing can damage your music. Now Playing and the notification update right away. **Reset** in the same dialog goes back to the files' tags.

**Playback**
- Background playback with a media notification and lock-screen controls.
- Queue with "play next" and "add to queue", shuffle and repeat, in two queue styles (Spotify and Strawberry).
- The queue sheet on Now Playing shows queued songs and everything after them. Drag to reorder, tap a song to play it now.
- A "Recently played" tab next to the queue lists the last 50 songs you played, newest first. Skipped songs are left out. Tap one to play it now without losing the queue. Hold one to select songs, then add them to the queue, another queue or a playlist. The song playing now counts once you have heard 30 seconds of it.
- **New playlist** suggests a name made from the songs: their main genres mixed ("Post-Rock & Ambient Session"), a genre and its decade ("2010s Shoegaze Mix"), a genre with its main artist, "Mostly <artist>", or the day and time ("Thursday Night Mix"). It is selected, so typing replaces it, and never repeats a playlist you already have.
- Select several songs in any song list (tracks, an album, artist, folder or playlist): long-press one, then tap more, or **Select all** for the songs shown. The bar at the bottom adds them to the queue, another queue, a **New queue** (its snackbar's **Play** switches to it) or a playlist, or removes them from the playlist you are in. Its ⋮ edits their tags or moves the files to the phone's trash after Android asks you (Android 11 and newer). **Undo** brings them back; Android deletes trashed files for good after 30 days. Back clears the selection. A single song's ⋮ menu has **Play next**, **Add to queue**, **Add to another queue**, **Add to playlist** and **Move to trash** (with Undo), and **More** for everything else, including those. Grid cards have the same ⋮ menu.
- Smart shuffle: Settings → Shuffle. Every song still plays, in an order you configure: favour songs you finish over ones you skip, hold back songs played in the last few days, and spread each artist through the list so the same one doesn't play within three songs. Off by default, which is plain random.
- Queued songs stay put when you shuffle (in the app, or from a car or Bluetooth device), jump to another song, or close the app.
- Reopening the app brings back the last song, paused where you left it, with shuffle as you left it.
- Sleep timer: pause after 15 to 60 minutes or at the end of the song, fading out over the last 10 seconds.
- Equalizer in Settings, with two modes and one on/off switch:
  - **Basic**: one slider per band your phone offers (usually 5).
  - **Advanced** (Android 9 and newer): a graphic equalizer with 10 octave bands or 31 third-octave bands, ±15 dB in half-dB steps, a curve of what you set, a preamp, and **Prevent clipping**, which lowers the volume by your biggest boost so it doesn't distort; a limiter catches any peaks left. Save your own presets (they carry over between 10 and 31 bands); long-press one to delete it. Double-tap a band to reset it. Built on Android's DynamicsProcessing effect.
  - Presets for both: Flat, Bass, Bass reducer, Treble, Treble reducer, Vocal, Rock, Pop, Jazz, Classical, Electronic, Acoustic, Spoken word and Loudness. Everything is remembered across restarts.
- Gapless playback between songs in the same format (sample rate and channels); a format change can leave a short gap.
- A waveform seek bar on Now Playing, with the file's format, bit depth, sample rate and bitrate above it. The waveform is the song's real loudness: the phone decodes the file once, in parallel segments, and keeps the 72 bars (72 bytes per song), so later opens are instant.
- Speed (0.5–2×), pitch and skip silence, from the speed button on Now Playing. They are remembered across restarts.
- Volume levelling (Settings → Advanced) keeps songs or albums at a similar volume, using the ReplayGain tags in your files (FLAC, MP3, M4A, Ogg and Opus's R128 tags). Songs without tags play unchanged, and nothing is scanned or changed.
- Lyrics from the file's tags or a matching `.lrc` file. Synced lyrics follow the song. If they run ahead or behind, the **−** and **+** buttons in the lyrics header shift them 0.5 s earlier or later; the shift is saved for that song.
- For a song without lyrics, tap **Download lyrics** on Now Playing to fetch them from open-source sources, tried in order: [LRCLIB](https://lrclib.net), [lyrics-api](https://github.com/lujjjh/lyrics-api) (synced), then [lyrics.ovh](https://github.com/NTag/lyrics.ovh) (plain). Synced when available. Only that song's title, artist, album and length are sent, and only when you tap.
- **Edit** in the lyrics header (or the pencil next to **Download lyrics**) lets you type or paste lyrics, then **Time the lines**: the song restarts and you tap as each line begins. **Undo** takes back a tap and replays from just before it. The result is saved as a synced `Song.lrc` next to the song. Editing synced lyrics shows each line's `[time]`, so fixing a word keeps the timing. On Android a `.lrc` is used over the lyrics in the file's tags, unless only the tags are synced.
- **Translate** in the lyrics header shows English in italics under each line, in sync with the song; tap **Original only** to hide it. Translation runs on the phone (Google ML Kit), so lyrics never leave it; the first use of a language downloads its model (about 30 MB). Lyrics written in Latin letters, like romaji, cannot be translated. Settings → Advanced → Translation languages lists the downloaded language packs; delete any of them to free space, and translating a song in that language downloads it again.
- **Latin letters** in the lyrics header shows each line in Latin letters underneath, on the phone (Android 10 and newer): Hindi, Punjabi, Korean, Russian, Chinese (pinyin) and more. Japanese keeps its kanji, since the phone has no Japanese reading for them; kana are converted.
- **Share** in the lyrics header turns up to five lines you tap into an image card, with the song and its cover, and opens the phone's share sheet (Android).
- Downloaded lyrics are saved as `Song.lrc` and translations as `Song.en.lrc` next to the song, so each song is fetched or translated once and other players can use the files. This needs the lyrics folder (Settings → Advanced → Lyrics folder) to be your music folder, for example `Music`, picked with write access; a folder picked before this showed as "read only" and must be picked again. Without one, they are kept in the app's storage.
- For missing or wrong artwork, open a song's ⋮ → **More** and tap **Download cover art**. It looks the album up on [MusicBrainz](https://musicbrainz.org) by album and artist, and by the song's title, for front covers from the [Cover Art Archive](https://coverartarchive.org), then on Deezer and iTunes, and shows them all to pick from (none of these needs an account or key). Only the album, title and artist are sent, and only when you tap. The picked cover is saved as `Song.jpg` for every song of that album, in the same place as downloaded lyrics, and shows instead of the art inside the file: in the app, the playback notification and the home-screen widget. **Remove downloaded cover** in the same menu deletes those files again.
- **Download covers and lyrics** (Settings) fills in the whole library at once: a cover for every album that has none (Cover Art Archive, then Deezer, then iTunes, used only when the album and artist names match) and lyrics for every song without any. Bulk lyrics come from LRCLIB only, and only when the song's length matches; songs LRCLIB marks as instrumental are skipped, so an instrumental never gets another song's words. (The single-song download still tries lyrics-api and lyrics.ovh too, since you see the result.) You choose covers, lyrics or both and start it by hand, for the whole library or for one artist or album you search for (names spelled with different capitals count as one). Covers and lyrics you already have are never replaced; downloads are saved like the single ones above. It can be stopped at any point, in the app or from its notification, which keeps Nova going in the background. Afterwards, **Retry** runs again only what was left: items stopped before they were reached, or whose sites could not be reached. What is left is remembered, so Retry still works after Nova is closed or the phone restarts. Turn on **Write into the files** and, when it is done, Nova also puts the covers and the lyrics it downloaded inside the songs, fills in a missing year, genre, album artist and track number from the album it matched (MusicBrainz, with gaps filled from iTunes or Deezer; tags the files already have are kept), writes your **Edit tags** fixes into the files, and gives each artist the spelling most of your songs use. Android asks once (per 500 files) before any file changes, each file is edited on a copy first, and CUE albums are left alone. Nova first reads each file's tags in place and only rewrites files where something would change, with progress shown ("Writing 12 of 59"); files that already have it all are counted as up to date, and if none need changing Android does not ask at all. To stop Android asking every time, the page offers to turn on Android's **All files access** for Nova (Android 11 and newer); Nova then writes the files directly.
- After picking an artist or album, **Remove downloaded lyrics** deletes the lyrics Nova downloaded for those songs and takes them out of the files it wrote them into; lyrics that came with the files or from a lyrics folder stay.
- A song's ⋮ → **More** → **Use an image from your phone**, or on the same page after picking an album, **Use an image from your phone** sets any picture from the phone as that album's cover, shrunk to at most 1200 pixels across (and turned the right way up). With **Write into the files** on, it goes inside the songs as well.
- **Write lyrics and cover into file** (a song's ⋮ → **More**, Android 11 and newer) puts its lyrics and downloaded cover into the file's own tags, so other players and devices see them. Android asks once before the file is changed. The edit is made on a copy first, and the song is only overwritten once that copy reads back correctly. Tags are written with [jaudiotagger](https://bitbucket.org/ijabz/jaudiotagger) (LGPL). Covers go into FLAC and Ogg files too; before, those failed with an UnsupportedOperationException.
- **Audio spectrum** (a song's ⋮ → **More**, Android) shows how loud each frequency is across the whole song, like Spek, with the format, sample rate, bit depth and bitrate. MP3, AAC and Opus cut off the highest sounds, so the app marks where the sound stops and says what that means: a real lossless file reaches the top, a FLAC made from an MP3 stops at the MP3's cut-off, and a 96 kHz file with only CD-quality sound is called out. **Compare** puts another file next to it, with other files of the same song listed first, so a FLAC and an MP3 of one song can be seen side by side. The song is decoded on the phone and the result is cached.
- **Library quality scan** (Settings → Advanced, Android) checks every lossless file for a lossy encoder's cut-off and lists the ones that are probably made from an MP3 or AAC, and high sample rate files with only CD-quality sound (upsampled). It samples three short slices of each file, then confirms anything it flags with the full Audio spectrum, so the list always agrees with the spectrum you see when you tap a song. You start it by hand; it shows progress and time left, can be stopped at any point (in the app or from its notification), and carries on from where it stopped. While it runs, a notification keeps Nova going in the background, even with no music playing. Changed files are checked again. About 35 minutes for 5,000 files.
- The playback notification shows each song's cover.
- In landscape, Now Playing shows the player on the left and lyrics on the right.

**Audiobooks**
- **Audiobooks** in the menu lists your books apart from your music: files Android files as audiobooks (for example in the phone's `Audiobooks` folder), `.m4b` files, and songs with the genre "Audiobook". Each album is a book and its files are chapters, played in order even with shuffle on.
- Every book remembers its chapter and position, also across restarts. Tap a book to carry on, or the ↻ button to start over. Speed and the sleep timer work as for music.
- Books stay out of the music library, shuffle and smart playlists. Chapter marks inside a single `.m4b` file are not read yet, so a one-file book plays as one long chapter.

**Endless play**
- Settings → **Endless play** (off until you turn it on): when a list is about to end, Nova adds songs like the last ones you played, by the same artist or album, the same genres or a similar year, and keeps going. Songs you play to the end come up more, songs you skip less, and nothing just played comes back. Repeat and audiobooks are left alone.

**Queues**
- Up to 20 queues, Musicolet style. A song's ⋮ → **Play in a new queue** starts one; the queue you were in keeps its songs, the song it was on and the spot in it. Switch with the chips at the top of the Queue sheet; long-press a chip to rename or delete that queue. Queues come back after a restart, each in its own order. **Add to another queue** (a song's ⋮, its **More**, or the selection bar) adds songs to the end of any queue without switching to it, or to a new one that waits until you switch to it. Long-press an album, artist or folder to put all its songs into the queue playing now, another queue or a new one.

**Bit-perfect USB output** (Android 14 and newer)
- Settings → Advanced → **Bit-perfect USB output** sends each song to a USB DAC at its own sample rate and bit depth, past Android's mixer and resampling, using Android's bit-perfect mixer mode. Nova picks the DAC mode that matches the playing song and switches with every song; the setting shows what the DAC is getting, or why a song can't play bit-perfect (for example a sample rate the DAC lacks).
- The phone's volume no longer turns it down, so turn the DAC down first if it has no volume control of its own. Other apps are silent while Nova plays this way.
- It needs the phone maker to enable Android's bit-perfect USB mode. Where they haven't (for example the OnePlus CPH2717 on Android 16), the setting says so and music plays through Android's mixer as usual.

**Playlists**
- Make your own playlists and drag songs into any order.
- Make a playlist from what you've played: My Playlists → From history (or Make a playlist from these on the Recently played tab). Pick today, 7 days, 30 days, a year or all time, untick anything you don't want, and name it. Skipped songs are left out.
- Export a playlist as `.m3u`, or import one from another player (songs are matched by file name).
- A heart on Now Playing adds the song to Favourites.
- Rate songs 1 to 5 stars under the title on Now Playing (tap the same star again to clear). Smart shuffle plays higher-rated songs sooner, and smart playlist rules can use **Rating** (unrated counts as 0).
- Smart playlists:
  - the last 50 songs played
  - the 50 newest songs
  - 50 random songs you have never played
  - a 50-song mix from a genre you pick, ranked by Thompson sampling on your plays and skips
  - Rediscover: songs you played at least three times, but not in the last 30 days
- Your own smart playlists from rules, for example "Genre has rock, Skips ≤ 0, Added (days ago) ≤ 365". Rules can use genre, artist, album, format, year, plays, skips, when a song was added and when you last played it. The playlist updates as your library and plays change.

**Look and feel**
- Built-in themes, including ones inspired by Outer Wilds, Rain World, Hollow Knight and Celeste, and Obel (black, off-white and red), each with a light, dark or system mode.
- **Wallpaper** theme (Android 12 and newer) takes its colors from your wallpaper, like Material You apps. A new wallpaper shows after the app restarts.
- More themes can be downloaded in the app from [`themes/catalog.json`](themes/catalog.json).
- Settings → Advanced → **Create theme** makes your own theme with a color wheel: background, cards, text and two accents, with a live preview and a warning when text would be hard to read. Parts of the app can also get their own color and font: the search bar, mini player, side menu, progress bar, player buttons, now playing title, lyrics and song list. Custom themes show a pencil in Appearance to edit or delete them, and are kept in backups.
- Bundled fonts (Inter, IBM Plex Sans, Space Grotesk, Lora, JetBrains Mono and [Obel Mono](https://typographic.systems/obel-mono), all under the SIL Open Font License), plus any [Google Fonts](https://fonts.google.com) family, picked from a searchable list that shows each font in its own face and downloaded in the app.
- Settings → Font → **Fonts from Typographic Systems** downloads fonts from [typographic.systems](https://typographic.systems), listed in [`fonts/catalog.json`](fonts/catalog.json). Each entry names the font's zip and the regular and bold files inside it, so a new font needs only a catalog entry; downloads are limited to typographic.systems over https.
- Adjustable text size.
- Settings → **App icon** (Android) switches the home-screen icon between ten designs: the planet and moon in four colours, plus Vinyl, Equalizer, Note, Play, Ripple and Cassette. Each has a themed (monochrome) version too. Launchers can take a few seconds to update, and some drop a pinned home-screen icon when it changes, so you may need to add Nova again. The icons are drawn by `tool/make_icon.py`, which also writes the previews in `assets/app_icons`.
- Settings → Look & feel changes how the player and library look. Pick a whole look (Classic, Glass, Poster, Turntable, Pure, Matching), then change any part of it:
  - player layout: classic, full-bleed cover, centered card, or a spinning vinyl record
  - player background: black, the cover's color, the cover's color fading to black, the blurred cover, or your theme's color
  - seek bar: bars, wave, dots, line, squiggle, thick pill, equalizer or segments
  - controls: plain, pills, circles or big minimal
  - artwork shape everywhere: square, rounded, circle, scallop or flower
  - title alignment, main page layout (list, compact, grid of covers, or text only), search bar, and a docked or floating mini player
  - extras: a volume slider for the phone's media volume, a full-screen lyrics view over the blurred cover, a progress strip on the mini player, library tabs on the main page, and a visualizer
- **Copy look** and **Paste look** share a look as a short code, for example with a friend's phone.
- The visualizer is off by default. Turning it on asks for Android's audio permission, which it uses only to read Nova's own sound, never the microphone.

**Also**
- Back up playlists, smart playlists, favourites, settings and listening stats to one file, and restore them on a new phone or after a reinstall.
- **Automatic backups** (Settings → Advanced): pick a folder once, ideally on the SD card, and Nova saves a backup there every week as `nova-auto-backup-<date>.json`, keeping the newest five. Only those automatic files are ever removed.
- A duplicate finder in Settings → Advanced: the same song in several files (title, artist and length match, ignoring tags like "(Remastered)"), best copy first. Hide the extra copies from the library without deleting anything. Group and sort the list like the library (by artist, album, genre, year or format; by recently added, longest or most played), with the same fast-scroll bar.
- Listening stats, with a year in review: your top song, artist, album and genre of any year as swipeable slides, ending in a card you can share (the ✨ button on Your Stats).
- Your Stats also shows, for this month, this year, all time or any dates you pick:
  - streaks: days in a row with music now, and your longest run
  - a listening calendar of the last year, one square per day; tap a day to see what you played
  - when you listen, as weekday by hour
  - minutes month by month, and how this month compares with the same days last month
  - new music vs favourites, and the artists you found in that time
  - on repeat: songs played most within one week
  - most skipped songs, and how much of each you usually hear
  - sessions: how many, their average length and your longest (a break of over 15 minutes starts a new one)
  - sound quality: listening by file format, and how much was lossless
  - how you listen: library, albums and artists, playlists or smart playlists, and how much on shuffle (kept from December 2026 on)
  - milestones for plays, hours and songs, with dates and progress to the next
- Tap an artist in Your Stats, or the stats button on an artist's page, for their minutes, plays, first and last listen, your top songs by them and how much of their songs you have heard.
- The table button on Your Stats exports your whole listening history as a CSV file for a spreadsheet.
- Home-screen widgets in two sizes.

## Download

Android: get the APK from the [latest release](https://github.com/HarshaanNiles010/nova_player/releases/latest) and open it on your phone. Each release has one APK per processor type; almost every recent phone needs **arm64-v8a**. There is no iPhone download; see [iPhone](#iphone) to build it yourself.

## Requirements

- Flutter with Dart 3.13.5 or newer (built with Flutter 3.47)
- Android 7.0 (API 24) or newer, or iOS 15 or newer (iPhone builds need Xcode and CocoaPods, for the translation library).

## Run it

```sh
git clone https://github.com/HarshaanNiles010/nova_player.git
cd nova_player
flutter pub get
flutter run
```

Grant the music permission when the app asks, so it can read your library.

## iPhone

iPhone apps cannot read the whole phone, so Nova on iOS plays:
- audio files you copy into the app (Finder → your iPhone → Files → Nova Player, or the Files app);
- folders you pick in Settings → Music folders (On My iPhone, iCloud Drive or a USB drive). iCloud songs must be downloaded to the phone first.

The Apple Music library is not used. Ogg and Opus files are skipped, since iOS cannot play them. Widgets, the equalizer, volume levelling, Latin letters and sharing cards, the lyrics folder picker, downloaded covers and rescanning are Android only; lyrics come from tags or a `.lrc` file next to the song. Restoring a backup closes the app; open it again to load the restored settings.

To keep playing and queueing fast, the iPhone player loads 40 songs around the one playing and adds more as it goes. So "Up next" shows about the next 40 songs, and going back with previous or repeat-all reaches at most 40 songs before where you started playing.

To install on your own iPhone:
1. Install Xcode, then run `sudo xcode-select -s /Applications/Xcode.app` and `sudo xcodebuild -runFirstLaunch`.
2. Open `ios/Runner.xcworkspace`, select the Runner target, and set your team under Signing & Capabilities (a free Apple ID works; change the bundle identifier if Xcode says it is taken).
3. Turn on Developer Mode on the iPhone (Settings → Privacy & Security), then build and install:
   ```sh
   flutter build ios --release
   xcrun devicectl device install app --device <UDID> build/ios/iphoneos/Runner.app
   ```
   `xcrun devicectl list devices` shows the UDID.
4. On the iPhone, trust your profile under Settings → General → VPN & Device Management.

With a free Apple ID the app stops opening after 7 days; build and install again to renew it.

## Release build

Release builds need your own signing key; the build stops instead of falling back to the debug key.

1. Create a keystore (keep it backed up; you need the same key to update the installed app):
   ```sh
   keytool -genkey -v -keystore ~/nova-player-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias nova
   ```
2. Create `android/key.properties`, which git ignores:
   ```properties
   storeFile=/absolute/path/to/nova-player-release.jks
   storePassword=...
   keyAlias=nova
   keyPassword=...
   ```
3. Build and install (arm64 matches almost every phone; the APK per processor type is far smaller than one for all):
   ```sh
   flutter build apk --release --split-per-abi
   adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
   ```

### Publishing a release

[`.github/workflows/release.yml`](.github/workflows/release.yml) builds and publishes a release whenever a `v*` tag is pushed. It checks the tag matches `pubspec.yaml`, installs packages exactly as `pubspec.lock` pins them, runs the analyzer and tests, then attaches one signed APK per processor type and their checksums.

It signs with your key from four repository secrets (Settings → Secrets and variables → Actions):

| Secret | Value |
|---|---|
| `KEYSTORE_BASE64` | the keystore file as base64: `base64 -i nova-player-release.jks \| pbcopy` on a Mac |
| `KEYSTORE_PASSWORD` | `storePassword` from `android/key.properties` |
| `KEY_PASSWORD` | `keyPassword` |
| `KEY_ALIAS` | `keyAlias` |

To release:
1. Raise `version:` in `pubspec.yaml`, for example `1.0.1+2` to `1.0.2+3`. The number after `+` must go up, or phones will not install the update.
2. Commit and push, then tag and push the tag:
   ```sh
   git tag -a v1.0.2 -m "Nova Player 1.0.2"
   git push origin v1.0.2
   ```
3. Watch it under the repository's Actions tab; the release appears when it finishes.

## Add a theme

Themes in the "Get more themes" screen come from [`themes/catalog.json`](themes/catalog.json) on the `main` branch. Phones pick up changes the next time that screen opens, with no app update needed. Each entry looks like this:

```json
{
  "id": "hades",
  "name": "Hades",
  "brightness": "dark",
  "background": "#170A0C",
  "surface": "#2A1215",
  "foreground": "#F3E3CF",
  "primary": "#E5482E",
  "secondary": "#7FD957"
}
```

`id` must be unique. Colors are `#RRGGBB`. `brightness` is `dark` or `light`. The app skips entries it cannot read.

## Project layout

| Path | What it holds |
| --- | --- |
| `lib/music_home_page.dart` | Most of the UI: library, Now Playing, playlists, settings |
| `lib/player_controller.dart`, `lib/queue_mode.dart` | Playback and the queue (just_audio) |
| `lib/equalizer_page.dart` | The equalizer screen, presets and restoring saved gains |
| `lib/lyrics_translation.dart` | On-device lyrics translation and the saved `.en.lrc` format |
| `lib/translation_models_page.dart` | Listing and deleting downloaded translation language packs |
| `lib/smart_playlists.dart` | Smart playlists and the genre-mix ranking |
| `lib/smart_shuffle.dart` | Smart shuffle settings and ordering |
| `lib/theme.dart`, `lib/downloads.dart` | Themes and fonts, plus downloading them, lyrics from LRCLIB and covers from MusicBrainz |
| `lib/quality_scan.dart`, `lib/quality_scan_page.dart` | Library quality scan: finding lossless files made from lossy ones |
| `lib/spectrum.dart`, `lib/spectrum_page.dart` | Audio spectrum: cut-off detection, verdicts and the compare page |
| `lib/theme_editor_page.dart` | Create theme page, color wheel and Google Fonts picker |
| `lib/listening_history.dart`, `lib/stats_page.dart`, `lib/stats_insights.dart` | Play history, stats and the deeper looks at it |
| `android/app/src/main/kotlin/` | MediaStore scanning, extra folders, lyrics and cover files, and widgets |
| `ios/Runner/AppDelegate.swift` | iPhone library scan, picked folders, artwork, lyrics and file picker |
| `themes/catalog.json` | Downloadable themes |
| `tool/make_icon.py` | Generates the launcher icon |

## Tests

```sh
flutter test
flutter analyze
```

## License

[Apache 2.0](LICENSE)
