# Siri and short audio commands

Echo provides localized App Shortcut phrases, action titles, entity labels and errors in English, Dutch, French, German, Spanish, Italian, Portuguese, Polish, Turkish, Japanese, Korean and Simplified Chinese. These use system localization rather than Echo's in-app `selectedLanguage`. Siri itself does not offer every one of these languages (Polish, for example); there the phrases are available in Shortcuts but not by voice. Siri's speech-recognition language and app routing are controlled by iOS: Echo cannot enable unrestricted multilingual Siri recognition or intercept commands that Siri sends elsewhere.

The ten automatically discoverable shortcuts cover **play music** (to your taste), songs, playlists, favorites, shuffle on/off, repeat this song, repeat off, Flow and favoriting the current song. Each has several phrasings per language, for example “Speel muziek in Echo”, “Speel iets in Echo”, “Herhaal in Echo”, “Zet herhalen aan in Echo”, “Herhaal dit nummer in Echo”, “Zet shuffle uit in Echo” and “Play music in Echo”, “Repeat in Echo”, “Turn on shuffle in Echo”. Flow uses the playing song when available. Favoriting is idempotent: repeating the request never unfavorites a song.

**Play music** needs no title: Echo ranks the playable songs in your library by what you play, finish and favorite (the same ranking as Home's recommendations), starts a varied mix from the best of them (different artists, not always the same first song) and keeps going with taste-based autoplay. “Shuffle my music in Echo” with nothing playing starts the same mix shuffled, and “resume” with nothing to resume starts it too.

### Siri's own media commands

Saying “repeat”, “shuffle”, “pause” or “next” while Echo is playing goes to Siri's built-in media commands, not to Echo's App Shortcuts. Echo now answers repeat (one, all, off) and shuffle through the system remote-command center, so “Herhaal dit nummer”, “Herhaal alles”, “Zet shuffle uit” work with or without “in Echo”; before, Siri replied that Echo didn't support it. Echo also reports its current repeat and shuffle state to the system.

Requests that Siri turns into a SiriKit play-media request are handled as well:

- No title (“Speel muziek met Echo”, “Play something on Echo”): the taste mix, instead of “Echo doesn't support that”.
- An artist or genre in your library (“Speel muziek van Coldplay met Echo”): that artist's or genre's songs, best-liked first, or shuffled when asked.
- Songs and playlists keep the existing fuzzy matching.

Additional actions in Apple Shortcuts include repeat all, removing a favorite, stopping Flow, pause/resume, next/previous, playback status, setting/cancelling the sleep timer and **Echo command**. They reuse the current library and playback manager; no AI provider or network call is needed to interpret a short command.

## Short names without saying Echo

Apple requires the application-name token in registered App Shortcut phrases. To invoke an exact short phrase without the app name, create a personal shortcut in Apple Shortcuts, add the relevant Echo action, and name it for example **Start de flow**, **Herhaal dit liedje**, **Start flow**, **Lance le flow** or **Starte Flow**. Siri can invoke that personal shortcut by its name; system recognition still applies.

For variable commands, create a personal shortcut containing **Echo command**, set its Command field to **Ask Each Time**, and invoke that shortcut. Dictated or typed text reaching this action is parsed against all twelve languages, independently of Echo's interface language. Japanese, Korean and Chinese commands may omit spaces and may put the app name first (“Echoで次の曲”, “在Echo里随机播放”); typo tolerance applies only to alphabetic scripts, because one character can flip such a command. Examples:

| English | Nederlands | Français | Deutsch |
| --- | --- | --- | --- |
| start flow from this song | start de flow uit dit liedje | lance le flow avec ce morceau | starte Flow mit diesem Lied |
| favorite this song | maak dit liedje favoriet | ajoute ce morceau aux favoris | markiere dieses Lied als Favorit |
| repeat this song | herhaal dit liedje | répète ce morceau | wiederhole dieses Lied |
| repeat | herhaal / zet herhalen aan | répète | wiederholen |
| play music | speel muziek / speel iets | joue de la musique | spiel Musik |
| sleep timer 30 minutes | slaaptimer 30 minuten | minuterie 30 minutes | Schlaftimer 30 Minuten |

| Español | Italiano | Português | Polski |
| --- | --- | --- | --- |
| repite esta canción | ripeti questa canzone | repete esta música | powtarzaj ten utwór |
| pon música | riproduci musica | toca música | puść muzykę |
| temporizador 30 minutos | timer 30 minuti | temporizador 30 minutos | wyłącznik czasowy 30 minut |

| Türkçe | 日本語 | 한국어 | 简体中文 |
| --- | --- | --- | --- |
| bu şarkıyı tekrarla | この曲をリピート | 이 노래 반복 | 单曲循环 |
| müzik çal | 音楽をかけて | 음악 틀어 줘 | 播放音乐 |
| 30 dakika sonra durdur | スリープタイマー30分 | 취침 타이머 30분 | 30分钟后停止 |

The command action tolerates one insertion, deletion, substitution or adjacent transposition in a word of at least five characters (for example “shuffel dit liedje”). It does not change short on/off words, drop negation, interpret multiple actions, or guess named-song commands. Unrecognized input fails without changing playback. Actual song and playlist entity searches retain the existing fuzzy matching; title words such as “Play” and “Start” are no longer stripped out of entity queries.

## Validation

Eight portable XCTest cases pass for all four languages, current-song commands, typo handling, opposite states, refusal of negation/compound/unknown commands, sleep-timer bounds, and independence from the app-language preference. Siri metadata keys and every localized shortcut parameter token were checked, and changed Swift files pass syntax parsing. No native build or Siri/device verification was run or monitored for this change, as requested. On-device verification is needed for Siri recognition, Shortcuts parameter prompting, background playback and localized App Shortcut registration.

The play-music, plain-repeat and system-command additions were checked by an emulation of the command parser (every new phrase maps to one action, negations and compounds are still refused) and by checking that each App Shortcut phrase has a translation with the same parameter tokens in all twelve languages and no duplicate phrase within a language. They have not been compiled or tried with Siri on a device yet.
