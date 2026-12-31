# Recording selection

A talk on media.ccc.de has many recordings: HD and SD videos, audio files, several languages, videos of only the slides, and documents. `RecordingChooser` decides which one is played. `PlaybackOptions` holds the recordings of a talk and what is selected. Users can choose another quality or language in the playback options menu.

## Rules

1. Only audio and video that the system can play is considered.
2. Videos whose folder starts with `slides` are left out, unless there is no other video.
3. **Quality:** the quality that the user chose before, or else HD. In Low Data Mode, SD is used instead of HD. If that quality isn't available, any other video is preferred over audio.
4. **Language:** the first of these that is available in that quality:
   1. the languages that the user arranged in the settings, in order, or else the language that the user chose before
   2. the original language, if it is one of the device's preferred languages
   3. the device's preferred languages, in order
   4. the original language
   5. the first language of the recordings
5. **File:** the one with the most languages that has the chosen language, so the player's audio menu is as complete as possible. If there are several, the first one in the API's response.

Most translations are live interpretations. That is why someone who understands the original gets to hear that, even if another language is higher on their list.

That doesn't apply once the user arranged the languages in the app's settings. That list replaces the device's languages, so rules 2 and 3 are skipped, and its order always wins over the original language.

The language is then also more important than the quality. If the first language is only available in SD, that is played instead of another language in HD. There are two limits: audio is not preferred over video to get a language, and in low data mode the quality still goes first.

`language` can have multiple parts, like `deu-eng-fra`. It is what the API claims, the file may have fewer audio tracks.

## The playback options menu

The menu offers the available qualities, and the files to choose from in the selected quality to hear another language.

- Newer talks have one file with all languages. The player's own audio menu switches between those, so our menu only shows which languages there are, like "Multi-language (German, English, French)". The menu in the tvOS player leaves that out, because the audio menu is next to it.
- Older talks and audio files have a file for each language. Those are listed by language, with the original language first.
- A file is left out if another file has all of its languages. This relies on `language` in the API being right.
- Languages that are only available in another quality are not listed.

Files with the same languages, such as different camera perspectives, can't be told apart yet. Only the first one is offered.

## What is remembered

| Choice | Remembered |
| --- | --- |
| HD or SD | Yes, except in Low Data Mode |
| Audio only | No, it applies to a single talk |
| Language | Yes, when chosen in the playback options menu or the player's audio menu |
| Language, after arranging the languages in the settings | Yes, it is moved to the top of that list |
| File with multiple languages | No, it doesn't tell which language is preferred |

The system selects audio tracks by itself too, which must not be remembered. `PlaybackController` tells the difference with `mediaSelectionCriteriaCanBeAppliedAutomatically(to:)`, which is `false` once a track was selected explicitly.

`TalkViewModel` monitors the network while a talk is open, to know whether Low Data Mode is on. This determines the quality that the talk starts in, and whether a chosen quality is remembered. A choice in the tvOS player uses the state from when playback started. The quality doesn't change by itself during playback.

`PlaybackPreferences` has all input for these rules other than the talk itself, so new preferences or circumstances (like cellular connections) can be added there.

## Switching during playback

- `TalkViewModel` and `PlaybackController` each have their own `PlaybackOptions` value. A choice on the talk's screen is passed to the controller, and the screen follows the options of the controller while that has the same talk.
- `PlaybackController` loads the other file, and continues at the same position. This also works while the previous file is still loading, or after it failed.
- The language is set as a selection criterion on the player, so it also applies when a file is loaded again after a [mirror failure](playback-reliability.md).
- The system turns [subtitles](subtitles.md#which-language-is-shown) on again by itself, if they were on. A subtitle language that was chosen in the player is kept if the user arranged the languages.

## Formats

The app asks `AVURLAsset.isPlayableExtendedMIMEType(_:)` instead of having its own list. These are the results on iOS 27.3 and macOS 27.3 for the types that media.ccc.de uses:

| Playable | Not playable |
| --- | --- |
| `video/mp4`, `audio/mpeg`, `audio/ogg` | `video/webm`, `video/webm;codecs=av01`, `video/ogg`, `audio/opus` |

The system also reports that it can play `text/vtt` and HLS playlists, so only types that start with `audio` or `video` are considered.
