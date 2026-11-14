import XCTest
import UIKit
@testable import SpaceXTV

final class CardResolutionCacheTests: XCTestCase {
    private let checkedAt = Date(timeIntervalSince1970: 1_800_000_000)

    func testNegativeProbeExpiresSoTransientFailureCanRetry() {
        var cache = CardResolutionCache()
        let candidate = makeCandidate(fingerprint: "unchanged")

        cache.record(
            for: candidate,
            streamURL: nil,
            thumbnailURL: nil,
            isLive: nil,
            contentKind: .video,
            hasUsableContent: false,
            validFor: .failedProbe,
            now: checkedAt
        )

        XCTAssertFalse(cache.resolution(for: candidate, now: checkedAt.addingTimeInterval(899))?.hasUsableContent ?? true)
        XCTAssertNil(cache.resolution(for: candidate, now: checkedAt.addingTimeInterval(900)))
    }

    func testResolvedStreamExpires() {
        var cache = CardResolutionCache()
        let candidate = makeCandidate(fingerprint: "unchanged")
        let streamURL = URL(string: "https://video.pscp.tv/stream.m3u8")!

        cache.record(
            for: candidate,
            streamURL: streamURL,
            thumbnailURL: nil,
            isLive: false,
            contentKind: .video,
            validFor: .resolvedStream,
            now: checkedAt
        )

        XCTAssertEqual(cache.resolution(for: candidate, now: checkedAt.addingTimeInterval(604_799))?.streamURL, streamURL)
        XCTAssertNil(cache.resolution(for: candidate, now: checkedAt.addingTimeInterval(604_800)))
    }

    func testLiveStreamExpiresQuickly() {
        var cache = CardResolutionCache()
        let candidate = makeCandidate(fingerprint: "unchanged")

        cache.record(
            for: candidate,
            streamURL: URL(string: "https://video.pscp.tv/live.m3u8")!,
            thumbnailURL: nil,
            isLive: true,
            contentKind: .video,
            validFor: .liveStream,
            now: checkedAt
        )

        XCTAssertNotNil(cache.resolution(for: candidate, now: checkedAt.addingTimeInterval(899)))
        XCTAssertNil(cache.resolution(for: candidate, now: checkedAt.addingTimeInterval(900)))
    }

    func testExpiredLiveResultSurvivesForFallbackWithoutPostponingRetry() throws {
        var cache = CardResolutionCache()
        let candidate = makeCandidate(fingerprint: "unchanged")
        let streamURL = URL(string: "https://video.pscp.tv/live.m3u8")!
        cache.record(
            for: candidate, streamURL: streamURL, thumbnailURL: nil,
            isLive: true, contentKind: .video, validFor: .liveStream, now: checkedAt
        )
        let now = checkedAt.addingTimeInterval(901)
        XCTAssertNil(cache.resolution(for: candidate, now: now))
        let fallback = try XCTUnwrap(cache.resolution(for: candidate, now: now, allowingExpired: true))
        XCTAssertEqual(fallback.streamURL, streamURL)
        XCTAssertEqual(fallback.isLive, true)
        XCTAssertEqual(fallback.lastChecked, checkedAt)
        XCTAssertNil(cache.resolution(for: candidate, now: now.addingTimeInterval(1)))

        // A confirmed replay replaces the stale live state normally.
        cache.record(
            for: candidate, streamURL: streamURL, thumbnailURL: nil,
            isLive: false, contentKind: .video, validFor: .resolvedStream, now: now
        )
        XCTAssertEqual(cache.resolution(for: candidate, now: now)?.isLive, false)
    }

    func testExpiredFallbackCannotBeUsedForChangedContent() {
        var cache = CardResolutionCache()
        cache.record(
            for: makeCandidate(fingerprint: "old"),
            streamURL: URL(string: "https://video.pscp.tv/live.m3u8")!, thumbnailURL: nil,
            isLive: true, contentKind: .video, validFor: .liveStream, now: checkedAt
        )
        XCTAssertNil(cache.resolution(
            for: makeCandidate(fingerprint: "new"),
            now: checkedAt.addingTimeInterval(901), allowingExpired: true
        ))
    }

    func testUnknownLinkedBroadcastIsNotUpcomingButExplicitPreLiveIs() {
        var candidate = makeCandidate(fingerprint: "broadcast")
        candidate.allowsDeferredStreamResolution = true
        let discovery = BroadcastDiscovery()
        let unknown = discovery.broadcast(from: candidate, streamURL: nil)
        XCTAssertFalse(unknown.isUpcoming)
        XCTAssertNil(unknown.isLive)
        XCTAssertTrue(discovery.broadcast(from: candidate, streamURL: nil, isLive: false).isUpcoming)
        let live = discovery.broadcast(
            from: candidate, streamURL: URL(string: "https://video.pscp.tv/live.m3u8")!, isLive: true
        )
        XCTAssertEqual(live.isLive, true)
        XCTAssertFalse(live.isUpcoming)
        candidate.isUpcoming = true
        XCTAssertTrue(discovery.broadcast(from: candidate, streamURL: nil).isUpcoming)
    }

    func testDirectMediaRemainsCachedForSevenDays() {
        var cache = CardResolutionCache()
        let candidate = makeCandidate(fingerprint: "unchanged")

        cache.record(
            for: candidate,
            streamURL: URL(string: "https://video.twimg.com/replay.mp4")!,
            thumbnailURL: nil,
            isLive: nil,
            contentKind: .video,
            validFor: .directMedia,
            now: checkedAt
        )

        XCTAssertNotNil(cache.resolution(for: candidate, now: checkedAt.addingTimeInterval(604_799)))
        XCTAssertNil(cache.resolution(for: candidate, now: checkedAt.addingTimeInterval(604_800)))
    }

    func testGalleryRemainsCachedWithoutExpiry() {
        var cache = CardResolutionCache()
        let candidate = makeCandidate(fingerprint: "gallery")

        cache.record(
            for: candidate,
            streamURL: nil,
            thumbnailURL: URL(string: "https://pbs.twimg.com/media/photo.jpg")!,
            isLive: nil,
            contentKind: .gallery,
            now: checkedAt
        )

        XCTAssertEqual(
            cache.resolution(for: candidate, now: checkedAt.addingTimeInterval(365 * 24 * 60 * 60))?.contentKind,
            .gallery
        )
    }

    func testFingerprintChangeInvalidatesEntry() {
        var cache = CardResolutionCache()
        let original = makeCandidate(fingerprint: "variant-a")
        let updated = makeCandidate(fingerprint: "variant-b")

        cache.record(
            for: original,
            streamURL: URL(string: "https://video.twimg.com/variant-a.mp4")!,
            thumbnailURL: nil,
            isLive: nil,
            contentKind: .video,
            validFor: .directMedia,
            now: checkedAt
        )

        XCTAssertNil(cache.resolution(for: updated, now: checkedAt))
        XCTAssertNil(cache.resolution(for: original, now: checkedAt))
    }

    func testHostedCardChecksMergeWithoutReplacingNewerDeviceResults() {
        let candidate = makeCandidate(fingerprint: "unchanged")
        var deviceCache = CardResolutionCache()
        deviceCache.record(
            for: candidate,
            streamURL: URL(string: "https://video.pscp.tv/device.m3u8")!,
            thumbnailURL: nil,
            isLive: false,
            contentKind: .video,
            validFor: .resolvedStream,
            now: checkedAt
        )

        var hostedCache = CardResolutionCache()
        hostedCache.record(
            for: candidate,
            streamURL: URL(string: "https://video.pscp.tv/hosted.m3u8")!,
            thumbnailURL: nil,
            isLive: false,
            contentKind: .video,
            validFor: .resolvedStream,
            now: checkedAt.addingTimeInterval(-60)
        )

        XCTAssertEqual(deviceCache.merge(hostedCache), 0)
        XCTAssertEqual(deviceCache.resolution(for: candidate, now: checkedAt)?.streamURL?.absoluteString, "https://video.pscp.tv/device.m3u8")

        hostedCache.record(
            for: candidate,
            streamURL: URL(string: "https://video.pscp.tv/new-hosted.m3u8")!,
            thumbnailURL: nil,
            isLive: false,
            contentKind: .video,
            validFor: .resolvedStream,
            now: checkedAt.addingTimeInterval(60)
        )

        XCTAssertEqual(deviceCache.merge(hostedCache), 1)
        XCTAssertEqual(deviceCache.resolution(for: candidate, now: checkedAt)?.streamURL?.absoluteString, "https://video.pscp.tv/new-hosted.m3u8")
    }

    func testMediaFingerprintChangesWhenVariantChanges() {
        let discovery = BroadcastDiscovery()
        let first = makeMedia(variantURL: "https://video.twimg.com/variant-a.mp4", bitRate: 832_000)
        let updated = makeMedia(variantURL: "https://video.twimg.com/variant-b.mp4", bitRate: 2_176_000)

        XCTAssertNotEqual(discovery.mediaFingerprint(first), discovery.mediaFingerprint(updated))
    }

    func testRequiresMediaCollectionForMultiVideoAndMixedPosts() {
        let multiVideo = BroadcastCandidate(
            statusURL: URL(string: "https://x.com/spacex/status/1")!,
            streamURL: URL(string: "https://video.twimg.com/a.mp4"),
            subtitle: "collection",
            mediaItems: [
                PostMediaItem(id: "v1", kind: .video, streamURL: URL(string: "https://video.twimg.com/a.mp4")),
                PostMediaItem(id: "v2", kind: .video, streamURL: URL(string: "https://video.twimg.com/b.mp4")),
            ]
        )
        let mixed = BroadcastCandidate(
            statusURL: URL(string: "https://x.com/spacex/status/2")!,
            streamURL: URL(string: "https://video.twimg.com/a.mp4"),
            subtitle: "mixed",
            mediaItems: [
                PostMediaItem(id: "v1", kind: .video, streamURL: URL(string: "https://video.twimg.com/a.mp4")),
                PostMediaItem(id: "p1", kind: .photo, photoURL: URL(string: "https://pbs.twimg.com/photo.jpg")),
            ]
        )
        let singleVideo = BroadcastCandidate(
            statusURL: URL(string: "https://x.com/spacex/status/3")!,
            streamURL: URL(string: "https://video.twimg.com/a.mp4"),
            subtitle: "video",
            mediaItems: [
                PostMediaItem(id: "v1", kind: .video, streamURL: URL(string: "https://video.twimg.com/a.mp4")),
            ]
        )
        let photosOnly = BroadcastCandidate(
            statusURL: URL(string: "https://x.com/spacex/status/4")!,
            streamURL: nil,
            subtitle: "gallery",
            galleryImages: [
                GalleryImage(url: URL(string: "https://pbs.twimg.com/a.jpg")!),
                GalleryImage(url: URL(string: "https://pbs.twimg.com/b.jpg")!),
            ],
            mediaItems: [
                PostMediaItem(id: "p1", kind: .photo, photoURL: URL(string: "https://pbs.twimg.com/a.jpg")),
                PostMediaItem(id: "p2", kind: .photo, photoURL: URL(string: "https://pbs.twimg.com/b.jpg")),
            ]
        )

        let multiVideoOneStream = BroadcastCandidate(
            statusURL: URL(string: "https://x.com/spacex/status/5")!,
            streamURL: URL(string: "https://video.twimg.com/a.mp4"),
            subtitle: "partial",
            mediaItems: [
                PostMediaItem(id: "v1", kind: .video, streamURL: URL(string: "https://video.twimg.com/a.mp4")),
                PostMediaItem(id: "v2", kind: .video, streamURL: nil),
            ]
        )
        let multiVideoNoStreams = BroadcastCandidate(
            statusURL: URL(string: "https://x.com/spacex/status/6")!,
            streamURL: nil,
            subtitle: "unplayable",
            mediaItems: [
                PostMediaItem(id: "v1", kind: .video, streamURL: nil),
                PostMediaItem(id: "v2", kind: .video, streamURL: nil),
            ]
        )

        XCTAssertTrue(multiVideo.requiresMediaCollection)
        XCTAssertTrue(mixed.requiresMediaCollection)
        XCTAssertFalse(singleVideo.requiresMediaCollection)
        XCTAssertFalse(photosOnly.requiresMediaCollection)
        // Only one playable stream → single-video path, not a broken multi-item picker.
        XCTAssertFalse(multiVideoOneStream.requiresMediaCollection)
        XCTAssertEqual(multiVideoOneStream.playableCollectionMediaItems.count, 1)
        XCTAssertFalse(multiVideoNoStreams.requiresMediaCollection)
    }

    func testMediaSummaryLabelForCollectionAndGallery() {
        let collection = Broadcast(
            title: "Highlights",
            subtitle: "collection",
            sourceURL: URL(string: "https://x.com/spacex/status/1")!,
            sourceKind: .xBroadcast,
            contentKind: .collection,
            mediaItems: [
                PostMediaItem(id: "v1", kind: .video, streamURL: URL(string: "https://video.twimg.com/a.mp4")),
                PostMediaItem(id: "v2", kind: .video, streamURL: URL(string: "https://video.twimg.com/b.mp4")),
                PostMediaItem(id: "p1", kind: .photo, photoURL: URL(string: "https://pbs.twimg.com/photo.jpg")),
            ],
            artworkName: "rectangle.stack"
        )
        let gallery = Broadcast(
            title: "Photos",
            subtitle: "gallery",
            sourceURL: URL(string: "https://x.com/spacex/status/2")!,
            sourceKind: .xBroadcast,
            contentKind: .gallery,
            galleryImages: [
                GalleryImage(url: URL(string: "https://pbs.twimg.com/a.jpg")!),
                GalleryImage(url: URL(string: "https://pbs.twimg.com/b.jpg")!),
                GalleryImage(url: URL(string: "https://pbs.twimg.com/c.jpg")!),
            ],
            artworkName: "photo"
        )

        XCTAssertEqual(collection.mediaSummaryLabel, "2 videos · 1 photo")
        XCTAssertEqual(gallery.mediaSummaryLabel, "3 photos")
    }

    func testUnknownContentKindDecodesAsVideo() throws {
        let json = """
        {
          "id": "3B246719-1357-4D5E-8E6F-87D652C64F01",
          "title": "Test",
          "subtitle": "status",
          "sourceURL": "https://x.com/spacex/status/1",
          "sourceKind": "xBroadcast",
          "contentKind": "future_kind",
          "artworkName": "play"
        }
        """.data(using: .utf8)!

        let broadcast = try JSONDecoder().decode(Broadcast.self, from: json)
        XCTAssertEqual(broadcast.contentKind, .video)
    }

    func testMediaItemsDecodeSkipsUnknownKindEntries() throws {
        let json = """
        {
          "id": "3B246719-1357-4D5E-8E6F-87D652C64F01",
          "title": "Test",
          "subtitle": "status",
          "sourceURL": "https://x.com/spacex/status/1",
          "sourceKind": "xBroadcast",
          "contentKind": "collection",
          "artworkName": "play",
          "mediaItems": [
            {
              "id": "v1",
              "kind": "video",
              "streamURL": "https://video.twimg.com/a.mp4"
            },
            {
              "id": "bad",
              "kind": "hologram"
            },
            {
              "id": "p1",
              "kind": "photo",
              "photoURL": "https://pbs.twimg.com/photo.jpg"
            }
          ]
        }
        """.data(using: .utf8)!

        let broadcast = try JSONDecoder().decode(Broadcast.self, from: json)
        XCTAssertEqual(broadcast.mediaItems.map(\.id), ["v1", "p1"])
    }

    func testPhotoGalleryBroadcastPrefersFullSizePhotoURL() {
        let broadcast = Broadcast(
            title: "Mixed",
            subtitle: "collection",
            sourceURL: URL(string: "https://x.com/spacex/status/1")!,
            sourceKind: .xBroadcast,
            contentKind: .collection,
            mediaItems: [
                PostMediaItem(
                    id: "p1",
                    kind: .photo,
                    thumbnailURL: URL(string: "https://pbs.twimg.com/thumb.jpg"),
                    photoURL: URL(string: "https://pbs.twimg.com/photo.jpg?name=orig")
                ),
            ],
            artworkName: "photo"
        )

        let gallery = broadcast.photoGalleryBroadcast()
        XCTAssertEqual(gallery.galleryImages.first?.url.absoluteString, "https://pbs.twimg.com/photo.jpg?name=orig")
    }

    func testDuplicateXCardsChooseNewestPostEvenWhenBroadcastIDsDiffer() {
        let discovery = BroadcastDiscovery()
        let older = makeXBroadcastCandidate(
            postID: "older",
            broadcastID: "first-stream",
            publishedAt: checkedAt
        )
        let newer = makeXBroadcastCandidate(
            postID: "newer",
            broadcastID: "replacement-stream",
            publishedAt: checkedAt.addingTimeInterval(60)
        )

        let candidates = discovery.deduplicatedXCandidates([older, newer])

        XCTAssertEqual(candidates.count, 1)
        XCTAssertEqual(candidates.first?.originalPostID, "newer")
        XCTAssertEqual(candidates.first?.statusURL.absoluteString, "https://x.com/i/broadcasts/replacement-stream")
    }

    func testDuplicateXCardsKeepFirstWhenDatesAreUnavailable() {
        let discovery = BroadcastDiscovery()
        let first = makeXBroadcastCandidate(postID: "first", broadcastID: "first-stream", publishedAt: nil)
        let second = makeXBroadcastCandidate(postID: "second", broadcastID: "second-stream", publishedAt: nil)

        let candidates = discovery.deduplicatedXCandidates([first, second])

        XCTAssertEqual(candidates.count, 1)
        XCTAssertEqual(candidates.first?.originalPostID, "first")
    }

    /// Pinned webcast must survive newer timeline quotes that inherit the same broadcast URL
    /// (see SpaceX cache: pinned flight-test link + later “Live webcast starts now” quote).
    func testDuplicateXCardsNeverReplacePinnedCandidateWithNewerQuote() {
        let discovery = BroadcastDiscovery()
        let pinned = makeXBroadcastCandidate(
            postID: "2080331023301161231",
            broadcastID: "1AJEmmYdMDnJL",
            publishedAt: checkedAt,
            title: "Watch Starship's thirteenth flight test",
            isPinned: true
        )
        let laterQuote = makeXBroadcastCandidate(
            postID: "2080779149442957514",
            broadcastID: "1AJEmmYdMDnJL",
            publishedAt: checkedAt.addingTimeInterval(30 * 60 * 60),
            title: "Live webcast of Starship's 13th flight test starts now",
            isPinned: false
        )

        let candidates = discovery.deduplicatedXCandidates([pinned, laterQuote])

        XCTAssertEqual(candidates.count, 1)
        XCTAssertEqual(candidates.first?.originalPostID, "2080331023301161231")
        XCTAssertTrue(candidates.first?.isPinned == true)
        XCTAssertEqual(
            candidates.first?.statusURL.absoluteString,
            "https://x.com/i/broadcasts/1AJEmmYdMDnJL"
        )
    }

    func testDuplicateXCardsPreferPinnedWhenItAppearsAfterUnpinnedDuplicate() {
        let discovery = BroadcastDiscovery()
        let unpinned = makeXBroadcastCandidate(
            postID: "timeline-copy",
            broadcastID: "1AJEmmYdMDnJL",
            publishedAt: checkedAt.addingTimeInterval(60),
            title: "Watch Starship's thirteenth flight test",
            isPinned: false
        )
        let pinned = makeXBroadcastCandidate(
            postID: "pinned",
            broadcastID: "1AJEmmYdMDnJL",
            publishedAt: checkedAt,
            title: "Watch Starship's thirteenth flight test",
            isPinned: true
        )

        let candidates = discovery.deduplicatedXCandidates([unpinned, pinned])

        XCTAssertEqual(candidates.count, 1)
        XCTAssertEqual(candidates.first?.originalPostID, "pinned")
        XCTAssertTrue(candidates.first?.isPinned == true)
    }

    func testSpaceXPlaybackPrefersMP4WithHLSFallback() {
        let mp4 = URL(string: "https://content.spacex.com/video.mp4")!
        let hls = URL(string: "https://content.spacex.com/video.m3u8")!

        let selection = SpaceXPlaybackURLs(mp4: mp4, hls: hls, prefersMP4Playback: true)

        XCTAssertEqual(selection?.primary, mp4)
        XCTAssertEqual(selection?.fallback, hls)
    }

    func testSpaceXPlaybackPrefersHLSWithMP4Fallback() {
        let mp4 = URL(string: "https://content.spacex.com/video.mp4")!
        let hls = URL(string: "https://content.spacex.com/video.m3u8")!

        let selection = SpaceXPlaybackURLs(mp4: mp4, hls: hls, prefersMP4Playback: false)

        XCTAssertEqual(selection?.primary, hls)
        XCTAssertEqual(selection?.fallback, mp4)
    }

    func testPagePlaybackUsesMP4WhenHLSIsUnavailable() throws {
        let body = """
        <video src="https://video.twimg.com/archive/high.mp4?tag=12"></video>
        """

        let streamURL = try BroadcastResolver().playbackURL(inPageBody: body)

        XCTAssertEqual(streamURL?.absoluteString, "https://video.twimg.com/archive/high.mp4?tag=12")
    }

    func testPagePlaybackStillPrefersHLSOverMP4() throws {
        let body = """
        <video src="https://video.twimg.com/archive/high.mp4"></video>
        <script>const stream = "https://video.pscp.tv/archive/master.m3u8?token=abc";</script>
        """

        let streamURL = try BroadcastResolver().playbackURL(inPageBody: body)

        XCTAssertEqual(streamURL?.absoluteString, "https://video.pscp.tv/archive/master.m3u8?token=abc")
    }

    func testDiscoversCurrentAndLegacyXWebScriptsWithGuestTokenFirst() {
        let body = """
        <link href="https://abs.twimg.com/x-web/x-web/assets/chunk-current.js">
        <script src="https://abs.twimg.com/responsive-web/client-web/main.legacy.js"></script>
        <script type="module" src="https://abs.twimg.com/x-web/x-web/entry-client-logged-out-abc.js"></script>
        <link href="https://abs.twimg.com/x-web/x-web/assets/guest-token-current.js">
        """

        let urls = BroadcastResolver().webScriptURLs(in: body).map(\.absoluteString)

        XCTAssertEqual(
            urls,
            [
                "https://abs.twimg.com/x-web/x-web/assets/guest-token-current.js",
                "https://abs.twimg.com/responsive-web/client-web/main.legacy.js",
                "https://abs.twimg.com/x-web/x-web/entry-client-logged-out-abc.js",
                "https://abs.twimg.com/x-web/x-web/assets/chunk-current.js",
            ]
        )
    }

    func testResolvesRelativeModuleImportsFromEntryScript() {
        let entry = """
        import{a}from"./assets/guest-token-BlE1zlHf.js";
        import{b}from"./assets/rolldown-runtime-CVOSB.js";
        const map=["assets/guest-token-BlE1zlHf.js","assets/other-chunk.js"];
        """
        let base = URL(string: "https://abs.twimg.com/x-web/x-web/entry-client-logged-out-Z7.js")!

        let urls = BroadcastResolver().webScriptURLs(in: entry, baseURL: base).map(\.absoluteString)

        XCTAssertEqual(urls.first, "https://abs.twimg.com/x-web/x-web/assets/guest-token-BlE1zlHf.js")
        XCTAssertTrue(urls.contains("https://abs.twimg.com/x-web/x-web/assets/rolldown-runtime-CVOSB.js"))
        XCTAssertTrue(urls.contains("https://abs.twimg.com/x-web/x-web/assets/other-chunk.js"))
    }

    func testDiscoversBacktickDynamicImports() {
        let entry = "const load=()=>import(`./assets/prefetch-tweet-result-by-rest-id-X9fhZGde.js`);"
        let base = URL(string: "https://abs.twimg.com/x-web/x-web/entry-client-logged-out-Z7.js")!

        let urls = BroadcastResolver().webScriptURLs(in: entry, baseURL: base).map(\.absoluteString)

        XCTAssertTrue(urls.contains("https://abs.twimg.com/x-web/x-web/assets/prefetch-tweet-result-by-rest-id-X9fhZGde.js"))
    }

    func testPrioritizesStartupBundlesAheadOfIconChunks() {
        let urls = [
            "https://abs.twimg.com/x-web/x-web/assets/icon-at-aaa.js",
            "https://abs.twimg.com/x-web/x-web/assets/startup-BKFmkUdL.js",
            "https://abs.twimg.com/x-web/x-web/assets/startup-vendor-CViFHjoW.js",
            "https://abs.twimg.com/x-web/x-web/assets/prefetch-tweet-result-by-rest-id-X9.js",
            "https://abs.twimg.com/x-web/x-web/assets/guest-token-current.js",
        ].compactMap(URL.init(string:))

        let ordered = BroadcastResolver().prioritizeWebScripts(urls).map(\.lastPathComponent)

        XCTAssertEqual(
            ordered,
            [
                "guest-token-current.js",
                "startup-BKFmkUdL.js",
                "prefetch-tweet-result-by-rest-id-X9.js",
                "icon-at-aaa.js",
                "startup-vendor-CViFHjoW.js",
            ]
        )
    }

    func testLargeModuleDoesNotEnqueueEveryChunk() {
        let discovered = [
            URL(string: "https://abs.twimg.com/x-web/x-web/assets/startup-AAA.js")!,
            URL(string: "https://abs.twimg.com/x-web/x-web/assets/prefetch-tweet-result-by-rest-id-BBB.js")!,
        ] + (1 ... 40).compactMap { URL(string: "https://abs.twimg.com/x-web/x-web/assets/route-\($0).js") }

        let queued = BroadcastResolver().nextWebScriptCandidates(discovered: discovered, queued: [], visited: [])

        XCTAssertEqual(queued.first?.lastPathComponent, "startup-AAA.js")
        XCTAssertEqual(queued.dropFirst().first?.lastPathComponent, "prefetch-tweet-result-by-rest-id-BBB.js")
        XCTAssertLessThanOrEqual(queued.count, 7)
    }

    func testSmallModuleImportsJumpAheadOfTheBacklog() {
        let discovered = [
            URL(string: "https://abs.twimg.com/x-web/x-web/assets/retweet-BrJHInlQ.js")!,
            URL(string: "https://abs.twimg.com/x-web/x-web/assets/startup-vendor-CViFHjoW.js")!,
        ]
        let backlog = (1 ... 30).compactMap { URL(string: "https://abs.twimg.com/x-web/x-web/assets/icon-\($0).js") }

        let queued = BroadcastResolver().nextWebScriptCandidates(discovered: discovered, queued: backlog, visited: [])

        XCTAssertEqual(queued.first?.lastPathComponent, "retweet-BrJHInlQ.js")
    }

    func testSmallModuleImportsStayBehindHigherPriorityQueuedScripts() {
        let discovered = [
            URL(string: "https://abs.twimg.com/x-web/x-web/assets/startup-vendor-CViFHjoW.js")!,
            URL(string: "https://abs.twimg.com/x-web/x-web/assets/rolldown-runtime-TDXjjWaw.js")!,
        ]
        let queued = [
            URL(string: "https://abs.twimg.com/x-web/x-web/assets/startup-dynamic-CPNaopl_.js")!,
            URL(string: "https://abs.twimg.com/x-web/x-web/assets/icon-1.js")!,
        ]

        let names = BroadcastResolver()
            .nextWebScriptCandidates(discovered: discovered, queued: queued, visited: [])
            .map(\.lastPathComponent)

        XCTAssertEqual(
            names,
            [
                "startup-dynamic-CPNaopl_.js",
                "rolldown-runtime-TDXjjWaw.js",
                "startup-vendor-CViFHjoW.js",
                "icon-1.js",
            ]
        )
    }

    func testStubTweetCardWithoutLegacyDecodesAsNoBindings() throws {
        let json = Data("""
        {"data":{"tweet_result_by_rest_id":{"result":{"card":{"id":"card-1"}}}}}
        """.utf8)
        let response = try JSONDecoder().decode(XTweetResultResponse.self, from: json)

        XCTAssertNil(response.data.tweetResult.result.card?.legacy?.bindingValues)
    }

    func testTweetCardLegacyBindingsStillDecode() throws {
        let json = Data("""
        {"data":{"tweetResult":{"result":{"card":{"legacy":{"binding_values":[{"key":"broadcast_state","value":{"string_value":"NOT_STARTED"}}]}}}}}}
        """.utf8)
        let response = try JSONDecoder().decode(XTweetResultResponse.self, from: json)
        let values = response.data.tweetResult.result.card?.legacy?.bindingValues

        XCTAssertEqual(values?.first?.key, "broadcast_state")
        XCTAssertEqual(values?.first?.value.stringValue, "NOT_STARTED")
    }

    func testBareAssetsImportsFromAssetsModuleDoNotDoubleAssetsPath() {
        let resolver = BroadcastResolver()
        let underAssets = URL(string: "https://abs.twimg.com/x-web/x-web/assets/fetcher-kZhW7aEb.js")!
        let entry = URL(string: "https://abs.twimg.com/x-web/x-web/entry-client-logged-out-Z7.js")!

        XCTAssertEqual(
            resolver.xWebPackageRoot(from: underAssets).absoluteString,
            "https://abs.twimg.com/x-web/x-web/"
        )
        XCTAssertEqual(
            resolver.xWebPackageRoot(from: entry).absoluteString,
            "https://abs.twimg.com/x-web/x-web/"
        )

        // Bare package-root map entries discovered while expanding an assets/* chunk.
        let chunk = """
        const map=["assets/guest-token-DiSJzCHN.js","assets/other-chunk.js"];
        import{a}from"./utils-Bde6ceBn.js";
        """
        let urls = resolver.webScriptURLs(in: chunk, baseURL: underAssets).map(\.absoluteString)

        XCTAssertEqual(urls.first, "https://abs.twimg.com/x-web/x-web/assets/guest-token-DiSJzCHN.js")
        XCTAssertTrue(urls.contains("https://abs.twimg.com/x-web/x-web/assets/other-chunk.js"))
        XCTAssertTrue(urls.contains("https://abs.twimg.com/x-web/x-web/assets/utils-Bde6ceBn.js"))
        XCTAssertFalse(urls.contains { $0.contains("/assets/assets/") })
    }

    func testSpaceXYouTubeWebcastCreatesWatchURL() {
        let webcast = SpaceXWebcast(
            videoId: "gjCSJIAKEPM",
            streamingVideoType: "youtube"
        )

        XCTAssertEqual(webcast.sourceKind, .youtube)
        XCTAssertEqual(webcast.url?.absoluteString, "https://www.youtube.com/watch?v=gjCSJIAKEPM")
    }

    func testSpaceXXWebcastStillCreatesBroadcastURL() {
        let webcast = SpaceXWebcast(
            videoId: "1YpK2V5M6Q",
            streamingVideoType: "x.com"
        )

        XCTAssertEqual(webcast.sourceKind, .xBroadcast)
        XCTAssertEqual(webcast.url?.absoluteString, "https://x.com/i/broadcasts/1YpK2V5M6Q")
    }

    func testSpaceXXLiveStudioWebcastCreatesBroadcastFallbackURL() {
        // Upcoming flight-test missions use this type before the archived CMS video is published.
        let webcast = SpaceXWebcast(
            videoId: "1AJEmmYdMDnJL",
            streamingVideoType: "x-live-studio"
        )

        XCTAssertEqual(webcast.sourceKind, .xBroadcast)
        XCTAssertEqual(webcast.url?.absoluteString, "https://x.com/i/broadcasts/1AJEmmYdMDnJL")
    }

    func testEmptySpaceXWebcastHasNoPlayableURL() {
        // Holding mission records (e.g. starship-flight-13) ship with empty webcasts[].
        let webcast = SpaceXWebcast(videoId: nil, streamingVideoType: nil)
        XCTAssertNil(webcast.url)
        XCTAssertNil(webcast.sourceKind)
    }

    func testUpcomingFlightTestCandidatesSortBeforeCompletedOnes() {
        let completed = BroadcastCandidate(
            statusURL: URL(string: "https://www.spacex.com/launches/starship-flight-12")!,
            streamURL: nil,
            title: "Starship's Twelfth Flight Test",
            subtitle: "Starship flight test",
            publishedAt: Date(timeIntervalSince1970: 1_780_000_000),
            isUpcoming: false
        )
        let upcoming = BroadcastCandidate(
            statusURL: URL(string: "https://www.spacex.com/launches/starship-flight-13")!,
            streamURL: nil,
            title: "Starship's Thirteenth Flight Test",
            subtitle: "Starship flight test",
            publishedAt: nil,
            isUpcoming: true
        )

        let sorted = [completed, upcoming].sortedByPublishedDateDescending()
        XCTAssertEqual(sorted.map(\.title), [
            "Starship's Thirteenth Flight Test",
            "Starship's Twelfth Flight Test",
        ])
    }

    func testNotStartedFailureUsesFriendlyTitleAndScheduledTime() {
        let start = Date(timeIntervalSince1970: 1_784_239_800) // 2026-07-16 22:10:00 UTC
        let now = Date(timeIntervalSince1970: 1_784_230_000)

        let future = BroadcastResolverError.notStarted(scheduledStart: start)
        XCTAssertEqual(future.failureTitle, "Livestream not started")
        let futureMessage = BroadcastResolverError.notStartedMessage(scheduledStart: start, now: now)
        XCTAssertTrue(futureMessage.contains("scheduled to start"), futureMessage)
        XCTAssertFalse(futureMessage.contains("should begin soon"), futureMessage)

        let pastMessage = BroadcastResolverError.notStartedMessage(
            scheduledStart: start,
            now: start.addingTimeInterval(60)
        )
        XCTAssertTrue(pastMessage.contains("should begin soon"), pastMessage)

        let unknown = BroadcastResolverError.notStarted(scheduledStart: nil)
        XCTAssertEqual(unknown.failureTitle, "Livestream not started")
        XCTAssertEqual(
            unknown.errorDescription,
            "This livestream has not started yet. Check back closer to the scheduled start time."
        )

        XCTAssertEqual(BroadcastResolverError.missingStream.failureTitle, "Stream unavailable")
    }

    func testXBroadcastDecodesScheduledStartAsStringOrNumber() throws {
        let expected = Date(timeIntervalSince1970: 1_784_239_800)

        let asString = """
        {"state":"NOT_STARTED","scheduled_start_ms":"1784239800000","pre_live_slate_url":"https://pbs.twimg.com/slate.jpg"}
        """.data(using: .utf8)!
        let stringBroadcast = try JSONDecoder().decode(XBroadcast.self, from: asString)
        XCTAssertEqual(stringBroadcast.scheduledStartDate, expected)
        XCTAssertTrue(stringBroadcast.hasNotStarted)
        XCTAssertNil(stringBroadcast.mediaKey)
        XCTAssertEqual(stringBroadcast.bestThumbnailURL?.absoluteString, "https://pbs.twimg.com/slate.jpg")

        let asNumber = """
        {"media_key":"28_1","state":"NOT_STARTED","scheduled_start_ms":1784239800000}
        """.data(using: .utf8)!
        let numberBroadcast = try JSONDecoder().decode(XBroadcast.self, from: asNumber)
        XCTAssertEqual(numberBroadcast.scheduledStartDate, expected)
        XCTAssertEqual(numberBroadcast.mediaKey, "28_1")
    }

    func testXBroadcastNotStartedWithoutMediaKeyStillDecodes() throws {
        let data = """
        {"status":"Starship Flight","state":"NOT_STARTED","scheduled_start_ms":"1784239800000"}
        """.data(using: .utf8)!
        let broadcast = try JSONDecoder().decode(XBroadcast.self, from: data)
        XCTAssertTrue(broadcast.hasNotStarted)
        XCTAssertNil(broadcast.mediaKey)
        XCTAssertEqual(broadcast.title, "Starship Flight")
        XCTAssertEqual(broadcast.scheduledStartDate, Date(timeIntervalSince1970: 1_784_239_800))
    }

    func testFlexibleMillisecondsDateAcceptsStringAndNumber() throws {
        let stringJSON = "\"1784239800000\"".data(using: .utf8)!
        let numberJSON = "1784239800000".data(using: .utf8)!
        let expected = Date(timeIntervalSince1970: 1_784_239_800)

        XCTAssertEqual(try JSONDecoder().decode(FlexibleMillisecondsDate.self, from: stringJSON).date, expected)
        XCTAssertEqual(try JSONDecoder().decode(FlexibleMillisecondsDate.self, from: numberJSON).date, expected)
    }

    func testBroadcastIsUpcomingDefaultsFalseAndRoundTrips() throws {
        let plain = Broadcast(
            title: "Replay",
            subtitle: "X status",
            sourceURL: URL(string: "https://x.com/spacex/status/1")!,
            sourceKind: .xBroadcast,
            artworkName: "play.rectangle"
        )
        XCTAssertFalse(plain.isUpcoming)

        let upcoming = Broadcast(
            title: "Starship's Thirteenth Flight Test",
            subtitle: "Starship flight test",
            sourceURL: URL(string: "https://www.spacex.com/launches/starship-flight-13")!,
            sourceKind: .xBroadcast,
            artworkName: "play.tv",
            isUpcoming: true
        )
        XCTAssertTrue(upcoming.isUpcoming)

        let encoded = try JSONEncoder().encode(upcoming)
        let decoded = try JSONDecoder().decode(Broadcast.self, from: encoded)
        XCTAssertTrue(decoded.isUpcoming)

        // Older cache blobs without the field must decode as not upcoming.
        let legacyJSON = """
        {
          "id": "3B246719-1357-4D5E-8E6F-87D652C64F01",
          "title": "Legacy",
          "subtitle": "X status",
          "sourceURL": "https://x.com/spacex/status/1",
          "sourceKind": "xBroadcast",
          "artworkName": "play.rectangle"
        }
        """.data(using: .utf8)!
        let legacy = try JSONDecoder().decode(Broadcast.self, from: legacyJSON)
        XCTAssertFalse(legacy.isUpcoming)
    }

    @MainActor
    func testLoadMoreRequiresBearerTokenMode() {
        let broadcast = Broadcast(
            title: "Cached broadcast",
            subtitle: "X status",
            sourceURL: URL(string: "https://x.com/spacex/status/123")!,
            sourceKind: .xBroadcast,
            artworkName: "play.rectangle"
        )
        let library = BroadcastLibrary(previewBroadcasts: [broadcast])

        XCTAssertFalse(library.usesXAPIBearerToken)
        XCTAssertFalse(library.canLoadMore)

        library.usesXAPIBearerToken = true

        XCTAssertTrue(library.canLoadMore)
    }

    @MainActor
    func testNeedsNearLaunchRefreshWithinFiveMinutesWithoutLiveCard() {
        let broadcast = Broadcast(
            title: "Replay",
            subtitle: "X status",
            sourceURL: URL(string: "https://x.com/spacex/status/123")!,
            sourceKind: .xBroadcast,
            artworkName: "play.rectangle",
            isLive: false
        )
        let library = BroadcastLibrary(previewBroadcasts: [broadcast])
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        XCTAssertTrue(
            library.needsNearLaunchRefresh(
                launchDate: now.addingTimeInterval(4 * 60),
                now: now
            )
        )
        // Inclusive T−5 boundary.
        XCTAssertTrue(
            library.needsNearLaunchRefresh(
                launchDate: now.addingTimeInterval(BroadcastLibrary.nearLaunchRefreshWindow),
                now: now
            )
        )
        XCTAssertFalse(
            library.needsNearLaunchRefresh(
                launchDate: now.addingTimeInterval(6 * 60),
                now: now
            )
        )
        XCTAssertFalse(
            library.needsNearLaunchRefresh(
                launchDate: now.addingTimeInterval(-30),
                now: now
            )
        )
        // Exactly at launch is not "upcoming within window".
        XCTAssertFalse(
            library.needsNearLaunchRefresh(
                launchDate: now,
                now: now
            )
        )
    }

    @MainActor
    func testNeedsNearLaunchRefreshAllowsAnotherLaunchWhenLiveCardPresent() {
        let live = Broadcast(
            title: "Launch",
            subtitle: "Live broadcast",
            sourceURL: URL(string: "https://x.com/i/broadcasts/abc")!,
            sourceKind: .xBroadcast,
            artworkName: "play.rectangle",
            isLive: true
        )
        let library = BroadcastLibrary(previewBroadcasts: [live])
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        XCTAssertTrue(
            library.needsNearLaunchRefresh(
                launchDate: now.addingTimeInterval(3 * 60),
                now: now
            )
        )
    }

    @MainActor
    func testNeedsNearLaunchRefreshTreatsNilIsLiveAsNotLive() {
        let unknown = Broadcast(
            title: "Status",
            subtitle: "X status",
            sourceURL: URL(string: "https://x.com/spacex/status/123")!,
            sourceKind: .xBroadcast,
            artworkName: "play.rectangle",
            isLive: nil
        )
        let library = BroadcastLibrary(previewBroadcasts: [unknown])
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        XCTAssertTrue(
            library.needsNearLaunchRefresh(
                launchDate: now.addingTimeInterval(2 * 60),
                now: now
            )
        )
    }

    private func makeCandidate(fingerprint: String) -> BroadcastCandidate {
        BroadcastCandidate(
            statusURL: URL(string: "https://x.com/spacex/status/123")!,
            streamURL: nil,
            subtitle: "X status",
            originalPostID: "123",
            contentFingerprint: fingerprint
        )
    }

    private func makeMedia(variantURL: String, bitRate: Int) -> XAPIMedia {
        XAPIMedia(
            mediaKey: "media-key",
            type: "video",
            variants: [
                XAPIMediaVariant(
                    bitRate: bitRate,
                    contentType: "video/mp4",
                    url: URL(string: variantURL)!
                ),
            ],
            previewImageURL: URL(string: "https://pbs.twimg.com/media/preview.jpg"),
            url: nil,
            width: 1920,
            height: 1080,
            altText: "Launch"
        )
    }

    private func makeXBroadcastCandidate(
        postID: String,
        broadcastID: String,
        publishedAt: Date?,
        title: String = "Launch of Falcon 9",
        isPinned: Bool = false
    ) -> BroadcastCandidate {
        BroadcastCandidate(
            statusURL: URL(string: "https://x.com/i/broadcasts/\(broadcastID)")!,
            dedupeKey: "broadcast:\(broadcastID)",
            streamURL: nil,
            title: title,
            subtitle: isPinned ? "Pinned X broadcast link" : "X broadcast link",
            tweetText: "\(title) https://t.co/\(postID)",
            publishedAt: publishedAt,
            allowsDeferredStreamResolution: true,
            isPinned: isPinned,
            originalPostID: postID,
            contentFingerprint: postID
        )
    }
}


@MainActor
final class GalleryImageStoreTests: XCTestCase {
    func testWindowWrapsAndHandlesSmallGalleries() {
        let urls = (0..<8).map { URL(string: "https://example.com/\($0).jpg")! }
        XCTAssertEqual(GalleryImageStore.windowURLs(urls, around: 0), Set([urls[7], urls[0], urls[1], urls[2]]))
        XCTAssertEqual(GalleryImageStore.windowURLs(Array(urls.prefix(1)), around: 0), [urls[0]])
        XCTAssertTrue(GalleryImageStore.windowURLs([], around: 0).isEmpty)
    }

    func testPreparedImagesAreReusedAndDistantImagesEvicted() async {
        let image = UIImage(systemName: "photo")!
        let store = GalleryImageStore { _ in image }
        let urls = (0..<8).map { URL(string: "https://example.com/\($0).jpg")! }
        await store.prefetch(urls, around: 0)
        XCTAssertEqual(Set(store.images.keys), Set([urls[7], urls[0], urls[1], urls[2]]))
        let cached = await store.load(urls[0])
        XCTAssertTrue(cached === image)
        await store.prefetch(urls, around: 4)
        XCTAssertEqual(Set(store.images.keys), Set([urls[3], urls[4], urls[5], urls[6]]))
        store.cancelAll()
        XCTAssertTrue(store.images.isEmpty)
    }

    func testFailureIsRecordedWithoutCachingAnImage() async {
        let store = GalleryImageStore { _ in nil }
        let url = URL(string: "https://example.com/failed.jpg")!
        let result = await store.load(url)
        XCTAssertNil(result)
        XCTAssertTrue(store.failedURLs.contains(url))
        XCTAssertTrue(store.images.isEmpty)
    }

    func testConcurrentLoadsShareRequestAndCancellationDoesNotRepopulateCache() async {
        let gate = GalleryImageTestGate()
        let store = GalleryImageStore { _ in await gate.fetch() }
        let url = URL(string: "https://example.com/delayed.jpg")!
        var started = 0
        let first = Task { started += 1; return await store.load(url) }
        let second = Task { started += 1; return await store.load(url) }
        while started < 2 { await Task.yield() }
        while await gate.count == 0 { await Task.yield() }
        store.cancelAll()
        await gate.finish()
        _ = await first.value
        _ = await second.value
        let count = await gate.count
        XCTAssertEqual(count, 1)
        XCTAssertTrue(store.images.isEmpty)
        XCTAssertTrue(store.failedURLs.isEmpty)
    }
}

private actor GalleryImageTestGate {
    private var continuation: CheckedContinuation<UIImage?, Never>?
    private(set) var count = 0

    func fetch() async -> UIImage? {
        count += 1
        return await withCheckedContinuation { continuation = $0 }
    }

    func finish() {
        continuation?.resume(returning: UIImage(systemName: "photo"))
        continuation = nil
    }
}
