# Changelog

All notable, user-facing changes to Poimi, newest first. Hand-curated — only changes
worth telling users about, in plain language (not a commit log). The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions are the app's
`MARKETING_VERSION` (the single source of truth in the Xcode project), semver.

## [Unreleased]

## [1.1.1] — 2026-12-14

### Fixed
- Deleting an album while its photos are loading no longer crashes Poimi.
- Deleting your only album after opening it no longer crashes Poimi.
- On iPad, reopening an album and saving again while the first save is in progress
  adds your new picks to the same album in Photos without creating a duplicate.
- Saving directly from Overview now shows how many photos and videos you reviewed
  on days you marked done, even if you haven't opened a day in this session.
- The "Reset all progress" confirmation button now shows how many picks you'll lose
  (for example, "Discard 34 picks") instead of displaying formatting codes.

## [1.1.0] — 2026-10-15

### Added
- Album settings can now clear which days you've marked done without discarding
  your picks — so you can walk an album again from the start.

### Changed
- You can now choose what an album reviews: photos only, photos and videos, or
  videos only. Switching is just a lens — it never changes the picks or the days
  you've marked done.
- iPad: the photo viewer now opens much larger, filling the screen instead of a small
  centred window with a wide empty margin around it.
- Swiping to the next or previous day in the review grid lands on its photos
  instead of a screen of loading spinners: while you work on one day, the start
  of the days either side is loaded ahead of you.
- The Overview's pacing card no longer repeats its estimate twice: the small
  "projected ~N" label under the bar is gone, since the headline above it already
  says "At this pace: ~N photos".

### Fixed
- Album settings no longer under-states what “Reset” does: it is now “Reset all
  progress”, and both it and the new day-marks action say exactly what they
  clear before you confirm.
- Switching an album's media filter no longer un-marks days you'd already
  finished — a bug that could clear a whole album's progress after updating.
- The pacing estimate no longer reports a wildly inflated number (and an amber
  warning) when an album is set to review only photos or only videos.
- iPad: swiping between days no longer leaves the previous day's photos
  faintly showing through the sidebar.

## [1.0.2] — 2026-08-19

### Added
- A "What's New" screen that highlights what changed after you update the app.

### Fixed
- Setting an album's date range no longer gets stuck: you can now pick a start date
  later than the default end without the calendar greying out every later day.
- iPad: the app-settings button no longer opens a new Settings screen on every tap
  (it used to stack duplicates you had to back out of one at a time).

## [1.0.1] — 2026-08-07

### Changed
- New app icon.
- The review grid now runs edge-to-edge, all the way under the home indicator.

### Fixed
- VoiceOver announces the photo viewer's and completion screen's automatic
  transitions, and the text reads correctly under Reduce Transparency.

## [1.0.0] — 2026-08-06

### Added
- First public release. Hand-pick a year — or any date range — of your photo library
  into a single Apple Photos album: you choose every photo, toward a target count,
  with day- and trip-grouping to keep you oriented. Your library and originals are
  never changed; picks are copied into a new (or existing) Photos album on finish.
