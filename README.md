<p align="center">
  <img src="Resources/Assets.xcassets/AppIcon.appiconset/icon_128x128.png" width="96" height="96" alt="BetterShot clover icon">
</p>

<h1 align="center">BetterShot</h1>

<p align="center">
  <strong>Capture, edit, and share your screen. Native on macOS.</strong>
</p>

<p align="center">
<a href="https://trendshift.io/repositories/18174?utm_source=trendshift-badge&amp;utm_medium=badge&amp;utm_campaign=badge-trendshift-18174" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/18174/daily?language=Swift" alt="KartikLabhshetwar%2Fbetter-shot | Trendshift" width="250" height="55"/></a>
</p>

<p align="center">
  <a href="https://github.com/KartikLabhshetwar/better-shot/releases/latest"><img src="https://img.shields.io/github/v/release/KartikLabhshetwar/better-shot?label=release" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-14.0+-black.svg" alt="macOS 14 or later">
  <a href="https://github.com/KartikLabhshetwar/better-shot/actions/workflows/build.yml"><img src="https://github.com/KartikLabhshetwar/better-shot/actions/workflows/build.yml/badge.svg" alt="Build status"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-BSD%203--Clause-green.svg" alt="BSD 3-Clause license"></a>
</p>

<p align="center">
  <a href="https://github.com/KartikLabhshetwar/better-shot/releases/latest">Download</a> ·
  <a href="https://bettershot.site">Website</a> ·
  <a href="CHANGELOG.md">Changelog</a> ·
  <a href="CONTRIBUTING.md">Contribute</a> ·
  <a href="https://github.com/KartikLabhshetwar/better-shot/issues">Report a bug</a>
</p>

BetterShot is a free, open-source Mac app for screenshots, screen recordings,
and image and video editing. No account or subscription.

![BetterShot image editor with editable annotations and background controls](bettershot-landing/public/features/screenshot-editor-dark.webp)

## Install

```bash
brew install --cask bettershot
```

Or download the Apple silicon or Intel `.dmg` from
[Releases](https://github.com/KartikLabhshetwar/better-shot/releases/latest).

Requires macOS 14 or later. Microphone narration needs macOS 15, and narration
subtitles and teleprompter speech tracking need macOS 26.

## Features

- **Screenshots:** region, window, fullscreen, and scrolling capture, plus OCR and a color picker.
  Save as PNG, JPEG, HEIC, AVIF, or WebP.
- **Image editor:** arrows, shapes, text, numbered markers, highlights, and a highlighter pen that
  follows lines of text. Hide parts with blur, pixelate, or black out.
  Crop, rotate, flip, and frame captures with backgrounds, padding, corners, and shadow.
  Add pictures as objects or beside a capture, expand, resize, and balance the canvas, and
  save the edit as a project to go on with it later.
- **Recording:** a display, window, or area as a video or a GIF, with system audio, microphone,
  camera, and a teleprompter. Notifications and desktop icons can stay out of it.
- **Video editor:** cuts, speed, zooms, captions, masks, camera layouts, cursor styles, and 3D shots.
  Export MP4 or MOV at 30 or 60 fps, or a GIF. Open Video… edits a copy of an existing movie.
- **Text recognition:** on screen, or in image and PDF files. Choose the languages, and join
  wrapped lines into paragraphs in **Settings > Capture**.
- **Preview cards and pins:** copy, save, edit, pin, upload, or drag from a floating card with its
  buttons, its keys (`⌘C`, `⌘S`, Space, and more), or a right-click. Swipe it away with two fingers.
  Pins stay on top of every window, with any opacity, and let clicks through when you lock them.
- **Sharing:** browse everything in the Media Gallery, and share links through your own
  Cloudflare R2 bucket, with an end date or a password when you need one.

Editing never changes the original capture or the source recording. Only Rotate and Flip on a
preview card turn the original as well.

<details>
<summary>See the video editor</summary>

![BetterShot video editor with zoom controls, a clip timeline, and cut markers](bettershot-landing/public/features/video-editor-dark.webp)

</details>

## Getting started

1. Open BetterShot. Setup asks for Screen Recording and Accessibility access and
   where to save screenshots.
2. Press `⌘⇧4` and select an area.
3. Copy, Save, Edit, Pin, or Share from the floating preview.

| Action | Shortcut |
| --- | --- |
| Region screenshot | `⌘⇧4` |
| Capture history | `⌘⇧H` |
| Fullscreen screenshot | `⌘⇧3` |
| Capture previous region | `⌘⇧1` |
| Capture and recording bar | `⌘⇧2` |
| Recording options | `⌘⇧5` |
| OCR text scan | `⌘⇧O` |
| Color picker | `⌘⇧C` |

Change shortcuts in **Settings > Shortcuts**. New installs save screenshots to the
Desktop; change the folder and file names in **Settings > General > Saving**, and
what happens by itself after a capture, such as saving or copying, in **After Capture**
on the same page. **Recent Captures** can limit the library by number or by age.

To open a file from another app, choose **Open With > BetterShot** for an image or a movie, or
**Services > Recognize Text**, **Annotate**, or **Pin with BetterShot** for an image. BetterShot
works on a copy and never changes your file. A `.bettershotproj` project opens with a double-click.

## Permissions

| Permission | Used for |
| --- | --- |
| Screen & System Audio Recording | Screenshots, recordings, and system audio |
| Accessibility | Global shortcuts and the keys of preview cards |
| Input Monitoring | Cursor effects and shortcut overlays. Plain typing is never recorded. |
| Microphone | Voice in recordings |
| Camera | Camera recording |

If capture or shortcuts still fail after granting access, quit and reopen BetterShot.
When BetterShot opens at login before macOS applies Screen Recording access, it
offers to restart itself the first time you capture.

## Cloud sharing

Optional. Sharing uploads to a Cloudflare R2 bucket you own.

1. Create an R2 bucket with a public URL and an
   [API token](https://developers.cloudflare.com/r2/api/tokens/) with Object Read & Write access.
2. Enter the credentials in **Settings > Sharing**, choose the bucket's **Jurisdiction**
   if it has one, and click **Test Connection**.
3. Click **Share** on any capture to upload it and copy the link.

Credentials are stored in your login Keychain. Anyone with a link can view the capture, for as
long as it is in your bucket. The editors offer two limits when you click **Share**:

- **Link stops working after** 1 hour, 1 day, 3 days, or 7 days. These files go to a second
  bucket without public access: create one, let the same API token write to it, and enter it as
  **Private Bucket** in **Settings > Sharing**. BetterShot cannot check that this bucket is private.
  The link opens the file itself. It shows your R2 account ID and access key ID, never the secret
  key. The file stays in the bucket until you delete the cloud share in the Media Gallery.
- **Protect with a password.** BetterShot encrypts the capture on your Mac and uploads a web page
  that asks for the password and decrypts it in the browser. The file name, type, and title are
  encrypted too. The limit is 100 MB. BetterShot does not keep the password.

An earlier link to the same capture goes on working without these limits, so BetterShot asks whether
to remove it first.

Outside of sharing, BetterShot only goes online to check GitHub for updates. **Settings > About** can
turn that off.

## Automation

Trigger captures from Shortcuts, Raycast, or the terminal:

```bash
open 'bettershot://capture/region'
open 'bettershot://capture/region?x=100&y=200&width=800&height=600&delay=2&action=copy,save'
```

| Route | Action | Parameters |
| --- | --- | --- |
| `capture/region` | Region screenshot | area, `display`, `delay`, `cursor` (with an area), `action` |
| `capture/fullscreen` | Fullscreen screenshot | `display`, `delay`, `cursor`, `action` |
| `capture/window` | Window screenshot | `display`, `delay`, `action` |
| `capture/previous` * | The previous region again | `display`, `delay`, `cursor`, `action` |
| `capture/scroll` | Scrolling capture | area, `display`, `delay`, `autoscroll`, `action` |
| `ocr` | OCR text scan | area, or `filepath` of an image; `linebreaks` |
| `color-picker` | Color picker | |
| `record` | Open the recording bar, or record an area or a display at once | area, `display` |
| `record/stop` *, `record/pause` * | Stop, or pause and continue | |
| `open` * | Open an image, a movie, or a project | `filepath` |
| `pin` * | Pin an image or a movie | `filepath` |
| `annotate` * | Edit an image | `filepath` |
| `annotate/clipboard` * | Edit the image or movie on the clipboard, or else the last capture | |
| `history` *, `restore` * | Show the history bar, or the last capture again | |
| `desktop-icons/show` *, `desktop-icons/hide` *, `desktop-icons/toggle` * | Show or hide the desktop icons | |
| `settings` | Open Settings | `tab` |

Any web page can open such a link. Every parameter and the routes with * therefore do nothing
until you turn on **Settings > General > Automation**. An upload that a link asks for always shows
the picture first and waits for your answer. With sharing off, a link uploads nothing.

- An area is `x`, `y`, `width`, and `height` in points, from the lower left corner of the main display.
  All of it must lie on one display.
- `display` counts from 1, and `delay` is 0 to 60 seconds.
- `cursor`, `autoscroll`, and `linebreaks` are `true` or `false`.
- `action` replaces your After Capture choices: `copy`, `save`, `annotate`, `upload`, and `pin`,
  separated by commas.
- `filepath` is the absolute path of a file. Percent-encode it. Without one, `open`, `pin`, and
  `annotate` ask you for a file.
- `tab` is a page of Settings: `home`, `general`, `capture`, `overlay`, `recording`, `shortcuts`,
  `sharing`, or `about`.

## Build from source

Requires Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
git clone https://github.com/KartikLabhshetwar/better-shot.git
cd better-shot
make release
open .build/Build/Products/Release/BetterShot.app
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for Xcode setup, the code map, and tests.

## Contributing

Issues and pull requests are welcome. Read the [contributor guide](CONTRIBUTING.md)
and [Code of Conduct](CODE_OF_CONDUCT.md) first.

Built by [Kartik Labhshetwar](https://x.com/code_kartik) and
[contributors](https://github.com/KartikLabhshetwar/better-shot/graphs/contributors).
If BetterShot helps you, consider [supporting its development](https://www.buymeacoffee.com/code_kartik).
