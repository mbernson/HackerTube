# Playback reliability

Videos sometimes failed to play: the player showed a play icon with a strike through it, while the same talk played fine a moment later. HackerTube now requests a failed video again, which usually solves the problem without the user noticing more than a short delay.

## The problem

Recordings are served from `cdn.media.ccc.de`, which redirects every request to one of its mirrors. Sometimes a mirror is unreachable, but the CDN still redirects to it. When I did some testing on 21 December 2026, `berlin-ak.media.ccc.de` and `duesseldorf.media.ccc.de` both refused connections:

```
cdn.media.ccc.de ──302──> berlin-ak.media.ccc.de    connection refused (NSURLErrorDomain -1004)
cdn.media.ccc.de ──302──> ffmuc.media.ccc.de        OK
```

`AVPlayer` doesn't go back to the CDN for another mirror. The `AVPlayerItem` gets the status `failed`, which is final: an item can't be used again after that.

## Why it works this way

A new request to the CDN can be redirected to a different mirror. So the simplest solution is to do what the user would do: try again, with a new player item for the original URL.

The alternatives have drawbacks:

- **Choosing a mirror ourselves** requires a list of mirrors, and knowing which ones have the file. The CDN already keeps track of that, and the list would become outdated.
- **Checking the mirror before playback** adds a request to every video, also when nothing is wrong. The player makes its own request afterwards, which can be redirected to another mirror.
- **Loading the video data ourselves**, with an `AVAssetResourceLoaderDelegate`, gives full control over each request. It also means taking over the streaming from AVFoundation, which is a lot of code for this problem.
- **Only showing a retry button** leaves it to the user to solve a problem that the app can solve itself. We do show one as a last resort.

The drawback of our approach is that a retry can end up at the same mirror, or at another broken one. That is why there is more than one retry.

## How it works

1. `PlaybackController` observes the status of the current player item.
2. When it fails, `PlaybackRetryPolicy` decides from the error and the number of previous retries whether to try again, and after how long.
3. After the delay, the controller replaces the item with a new one for the same URL. The metadata and artwork are reused. Subtitles are added again, because a `PatchedAsset` keeps using the mirror that failed (see [Subtitles](subtitles.md#when-a-mirror-fails)).
4. The new item seeks to where playback failed, and plays if the video was supposed to be playing.
5. As soon as the video plays, the number of retries is reset.

There are four retries, after 0.25, 1, 2 and 4 seconds. The first one is quick, because a refused connection fails immediately and another mirror probably works. The later ones allow for a problem that takes longer to pass.

### Which errors are retried

Only errors that can be caused by a single mirror are retried:

| Error | Retried |
| --- | --- |
| Connection refused, lost or timed out | Yes |
| Host not found | Yes |
| Invalid certificate or failed TLS connection | Yes |
| Invalid response or missing file | Yes |
| No internet connection | No |
| Unsupported format, and everything else | No |

`AVFoundation` often wraps the network error in another error, so the underlying errors are checked as well.

### Keeping the user's intention

Replacing the item stops the player, and so does a failure. The state of the player therefore doesn't tell whether the user wants to watch, so the controller keeps track of that itself in `wantsToPlay`. It is cleared when the app or the user pauses, but not when playback stops because of a failure. A video that was paused stays paused after a retry.

Loading another talk cancels a pending retry.

### When all retries fail

`didFail` is set, and loading the same recording again starts over from the position where it failed. Without this, `load` would skip the recording because it is already loaded.

- **iOS:** the thumbnail with the play button returns in place of the player.
- **tvOS and visionOS:** the full-screen player keeps showing the error. The user can go back and choose Watch again.

## Results

I started the same talk six times in the iOS simulator on 21 December 2026. Two of the attempts were redirected to a broken mirror, and both were playing after one retry, within 1.5 seconds of the failure. In a later attempt, two mirrors failed in a row, and the second retry succeeded.

## Limitations

- Only a player item that fails is retried. If a video stalls without failing, it is left to `AVPlayer`.
- A mirror that fails halfway through a video makes it stall, without an error. In a test with a local server, it was therefore not retried. Videos that are streamed through `PatchedAsset` are an exception: after an error, or 10 seconds without data, `ResourceLoader` continues on another mirror.
- A mirror that is slow, but does respond, is not replaced by a faster one.
- A mirror that times out delays the first retry until the system gives up on the connection.

## Code

| File | Purpose |
| --- | --- |
| [`PlaybackRetryPolicy.swift`](../HackerTubePackages/Sources/VideoPlayback/Playback/PlaybackRetryPolicy.swift) | Decides whether and when to retry |
| [`PlaybackController.swift`](../HackerTube/Playback/PlaybackController.swift) | Detects failures and replaces the player item |
| [`TalkVideoPlayerView.swift`](../HackerTube/Features/Talk/TalkVideoPlayerView.swift) | Shows the play button again after the last retry on iOS |
| [`PlaybackRetryPolicyTests.swift`](../HackerTubePackages/Tests/VideoPlaybackTests/PlaybackRetryPolicyTests.swift) | Tests for the policy |
| [`PlaybackControllerTests.swift`](../HackerTubeTests/PlaybackControllerTests.swift) | Tests for giving up and loading again |

Retries are logged by `PlaybackController`. Filter the console on "Retry" or "Giving up" to see them.

## Sound that stops on HomePods

On an Apple TV with HomePods as its audio output, the sound of a talk stopped after a few minutes, while the video continued. Pausing and playing again, or seeking, brought it back. The player doesn't report anything when this happens: its status stays "playing", and there is no stall, error or route change. So the app can't detect it.

Others describe the same problem [on Apple's developer forum](https://developer.apple.com/forums/thread/866788) and [in Kivo](https://github.com/kivodev/kivo/issues/374). According to the forum post, it depends on how the file alternates between video and audio. The recordings that were affected here alternate every few hundredths of a second. The underlying cause is unknown.

On tvOS, `MediaLayout` therefore puts the data in a different order, with half a second of every track at a time:

1. It calculates new positions for all chunks, and writes those to the header that `PatchedAsset` already serves from memory.
2. `ResourceLoader` requests the original data from the server, and puts it in the new order while it is being loaded.

The video and audio data itself doesn't change. If a file can't be reordered, for example because its header is malformed, it is played as it is.

The drawback is that all videos on tvOS are now streamed through our own resource loader.

## Switching languages on HomePods

When the audio track is switched on an Apple TV that plays on HomePods, the player often goes back to the start or to another earlier position. After that, pausing stops the video, but not the sound. Both also happen when the original file is played directly. They don't happen in the simulator.

`PlaybackController` therefore replaces the player item when its audio track changes, and starts the new one at the same position with the selected track. This interrupts playback for about a second. It is only done on tvOS, when the sound is played over AirPlay. Seeking back to the previous position solved the first problem, but not the second one, not even when pausing the player first.
