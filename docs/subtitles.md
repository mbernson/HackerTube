# Subtitles

media.ccc.de publishes subtitles as separate SubRip (`.srt`) or WebVTT (`.vtt`) files, next to the video files. HackerTube adds them to the video as a native subtitle track while streaming, so they appear in the system player's own subtitle menu.

## Why it works this way

The website loads the subtitle file with a `<track>` element. AVFoundation has no public equivalent: `AVPlayer` only offers subtitles that are part of the media itself, either inside the file or listed in an HLS playlist.

We considered these alternatives:

- **`AVMutableComposition`** can combine the video with a WebVTT file, and the text is displayed. However, a composition has no media selection groups, so subtitles can't be turned off and the audio language menu disappears.
- **Drawing the text in an overlay** needs a custom subtitle menu, and the text wouldn't be visible in Picture in Picture.

A subtitle track inside the MP4 file has neither problem. The published files don't have one, so the app adds it.

## How it works

1. `PlaybackController` fetches the talk's recordings and selects the subtitles, using the same rule as the website (see [Which files are shown](#which-files-are-shown)).
2. `PatchedAsset` downloads the subtitle files and the header of the MP4 file (the `moov` box).
3. `SubtitleParser` converts each subtitle file to a list of cues with a start time, end time and plain text. Styling and positioning are dropped.
4. `MP4HeaderEditor` creates a new header that includes the subtitle tracks.
5. The player gets an `AVURLAsset` with a custom URL scheme (`hackertube-patched://`). AVFoundation doesn't know this scheme, so it asks our `AVAssetResourceLoaderDelegate` for the data.

If any of steps 1 to 4 fails, the original URL is played without subtitles. The reason is logged by `PlaybackController`.

### Which files are shown

| Type | State | Shown | |
| --- | --- | --- | --- |
| `application/x-subrip` | any | Yes | In the `todo` state, these are machine-generated transcripts |
| `text/vtt` | `todo` | No | Placeholders and unfinished transcripts |
| `text/vtt` | other | Yes | `auto` means generated automatically |

This matches `_player_video.haml` in [voctoweb](https://github.com/voc/voctoweb). In addition, files without any cue within the duration of the video are left out. Some placeholders have another state than `todo`, but they do have their message at `99:59:59`.

### Changing the header

An MP4 file consists of boxes. The `moov` box describes the tracks, and the `mdat` box contains the actual video and audio data:

```
Original:   ftyp | moov                  | mdat (video, audio)
Subtitled:  ftyp | moov + subtitle tracks | mdat (subtitles) | mdat (video, audio)
            └──────────── from memory ───────────────────────┘ └── from server ──┘
```

- Each subtitle file becomes a track in the `tx3g` (3GPP Timed Text) format.
- The samples of a track have to cover the full duration, so the gaps between cues are filled with empty samples. Cues that overlap are combined into one sample.
- The subtitle tracks share an alternate group, which makes them options in a single menu. They are disabled by default, so the system decides whether to show them based on the user's preferences.
- In a few files the header comes after the media data. It is replaced in the same way, but then the media data doesn't move.
- Otherwise, the video and audio data moves back by the number of bytes that were added. The header refers to that data by its position in the file, so all chunk offsets (`stco` and `co64`) are increased by the same amount.

### Repairing the audio tracks

A few files play multiple languages at once, and offer only one of them in the audio menu ([issue 41](https://github.com/mbernson/HackerTube/issues/41)). An example is `ccctube://talk/958d3055-3929-56b8-b71c-25b3a64f1902/play`. In the header of these files, more than one audio track is enabled, and every track has its own alternate group. We found three of them among 133 files with multiple languages from 39C3, and none among 145 from 38C3.

`MP4HeaderEditor` repairs this by giving the audio tracks a shared alternate group and enabling only the first one. It does the same for the video tracks, because AVFoundation shows the wrong one in these files.

- When subtitles are added, the header is repaired as well.
- Otherwise, `PlaybackController` checks MP4 files that have multiple languages according to the API. It asks AVFoundation how many audio tracks are enabled, which only needs the header. If the file is fine, the same asset is played, so its header isn't loaded twice.
- A file that has to be repaired is streamed by `PatchedAsset` without adding subtitles. It starts later, because the header is loaded again.
- If the check or the repair fails, the original file is played.

### Streaming

The resource loader answers requests for the replaced part of the file from memory. For everything else, it makes a range request to the server, with the position corrected for the added bytes. The video and audio data is passed on unchanged and is not stored.

The CDN redirects to a mirror. The mirror that served the header is used for the rest of the video as well.

`AVAssetResourceLoader` doesn't retain its delegate, so `PlaybackController` holds on to the `PatchedAsset` during playback.

### When a mirror fails

Some mirrors fail at times, or don't have all files (see [Playback reliability](playback-reliability.md)). There are two levels of retries, which both use `PlaybackRetryPolicy`:

- **Before playback**, `PatchedAsset` requests the header and the subtitle files again, up to two times. If the header or all subtitle files still fail, the video plays without subtitles.
- **When the player item fails**, `PlaybackController` creates a new `PatchedAsset`. The old one can't be used again, because it would keep using the broken mirror.

## Formats in the wild

On 28 December 2026 we sampled 26,700 of the 106,757 recordings in the API. 566 talks had subtitles, with 685 files in total:

- 84% of the files are SubRip. WebVTT is mostly used since 38C3. There are no other formats.
- All files are UTF-8. Line endings are both LF and CRLF.
- 12% of the files listed by the API don't exist (404). These are skipped.
- The video is MP4 for all but one of these talks, which only has WebM. Two of the MP4 files have the header at the end.

## Limitations

- Only `video/mp4` recordings are supported. AVFoundation can't play the other video formats (WebM and Ogg) either, see [Recording selection](recording-selection.md#formats).
- The system can add translations of its own to the menu, next to the subtitles from media.ccc.de. We have seen this on an iPhone with iOS 27.3.
- The menu shows only the language, not whether the subtitles were generated automatically (the `auto` state).
- The subtitles and the header are loaded before playback starts, which adds some delay. This has not been measured.
- A mirror that fails while the video is streaming makes it stall, without an error that starts a retry. This was tested with a local server. A video without subtitles does the same, except when the mirror fails before sending any video data: then only the plain video reports an error.
- A mirror that doesn't respond delays playback. Every attempt to load the header or a subtitle file times out after 10 seconds, and there are up to three attempts.
- Talks with a subtitle file that doesn't exist on any mirror start more than a second later, because its download is retried.
- AirPlay and playback on visionOS have not been tested. Picture in Picture works, but not all subtitle behavior in it has been checked. On tvOS, videos with added subtitles play and have a subtitle menu, but the subtitles themselves have not been checked. AirPlay may be a problem, because the receiver can't load the custom URL scheme by itself.

## Code

| File | Purpose |
| --- | --- |
| [`PlaybackController.swift`](../HackerTube/Playback/PlaybackController.swift) | Decides whether to add subtitles |
| [`PatchedAsset.swift`](../HackerTubePackages/Sources/VideoPlayback/Patching/PatchedAsset.swift) | Downloads the parts and streams the result, and checks whether a file needs repair |
| [`MP4HeaderEditor.swift`](../HackerTubePackages/Sources/VideoPlayback/Patching/MP4HeaderEditor.swift) | Adds subtitle tracks to the MP4 header and repairs it |
| [`SubtitleParser.swift`](../HackerTubePackages/Sources/VideoPlayback/Subtitles/SubtitleParser.swift) | Parses SubRip and WebVTT files |
| [`SubtitleTrack.swift`](../HackerTubePackages/Sources/VideoPlayback/Subtitles/SubtitleTrack.swift) | The parsed subtitles |
| [`SubtitleTests.swift`](../HackerTubePackages/Tests/VideoPlaybackTests/SubtitleTests.swift) | Tests for the parser |
| [`MP4HeaderEditorTests.swift`](../HackerTubePackages/Tests/VideoPlaybackTests/MP4HeaderEditorTests.swift) | Tests for changing the header |

To try it, open a talk that has subtitles, such as `ccctube://talk/67fc59ed-a487-5e7c-97bf-1a508a460e10/play`, and turn them on in the player's ••• menu.
