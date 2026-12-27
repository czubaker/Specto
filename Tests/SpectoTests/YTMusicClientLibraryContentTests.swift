// swiftlint:disable file_length

import Foundation
import Testing
@testable import Specto

// MARK: - YTMusicClientLibraryRequestTests

@Suite(.serialized, .tags(.api), .timeLimit(.minutes(1)))
@MainActor
struct YTMusicClientLibraryRequestTests {
    @Test("Library content fetches all saved album pages and stops on a repeated token")
    func libraryContentFetchesAllSavedAlbumPages() async throws {
        APICache.shared.invalidateAll()
        let session = MockURLProtocol.makeMockSession()
        let recorder = LibraryRequestRecorder()

        MockURLProtocol.setRequestHandler(for: session) { request in
            let url = try #require(request.url)
            let bodyData = try LibraryRequestTestSupport.bodyData(from: request)
            let body = try #require(
                JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
            )

            let payload: [String: Any]
            let statusCode: Int
            if let continuation = body["continuation"] as? String {
                recorder.appendCursor(continuation)
                switch continuation {
                case "albums-page-2":
                    payload = Self.libraryAlbumsContinuationPayload(
                        albumID: "MPREALBUMB",
                        title: "Album B",
                        nextPage: "albums-page-3"
                    )
                    statusCode = 200
                case "albums-page-3":
                    payload = Self.libraryAlbumsContinuationPayload(
                        albumID: "MPREALBUMC",
                        title: "Album C",
                        nextPage: "albums-page-2"
                    )
                    statusCode = 200
                default:
                    payload = [:]
                    statusCode = 400
                }
            } else if let browseID = body["browseId"] as? String {
                recorder.appendBrowseID(browseID)
                switch browseID {
                case "FEmusic_liked_albums":
                    payload = Self.libraryAlbumsPagePayload(
                        albumID: "MPREALBUMA",
                        title: "Album A",
                        nextPage: "albums-page-2"
                    )
                    statusCode = 200
                case "FEmusic_library_landing",
                     "FEmusic_liked_playlists",
                     "FEmusic_library_corpus_artists",
                     Playlist.uploadedSongsBrowseID:
                    payload = [:]
                    statusCode = 200
                default:
                    payload = [:]
                    statusCode = 400
                }
            } else {
                payload = [:]
                statusCode = 400
            }

            let data = try JSONSerialization.data(withJSONObject: payload)
            let response = try #require(
                HTTPURLResponse(
                    url: url,
                    statusCode: statusCode,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )
            )
            return (response, data)
        }
        defer { MockURLProtocol.reset(session: session) }

        let client = try await Self.makeAuthenticatedClient(session: session)
        let content = try await client.getLibraryContent()

        #expect(content.albums.map(\.id) == [
            "MPREALBUMA",
            "MPREALBUMB",
            "MPREALBUMC",
        ])
        #expect(recorder.cursors == [
            "albums-page-2",
            "albums-page-3",
        ])
        #expect(recorder.browseIDs.first == "FEmusic_library_landing")
        #expect(recorder.browseIDs.count == 5)
        #expect(Set(recorder.browseIDs.dropFirst()) == [
            "FEmusic_liked_playlists",
            "FEmusic_liked_albums",
            "FEmusic_library_corpus_artists",
            Playlist.uploadedSongsBrowseID,
        ])
        #expect(content.albumsSource == .partial)
    }

    @Test("Complete dedicated album results exclude landing-only previews")
    func completeDedicatedAlbumsExcludeLandingPreview() async throws {
        APICache.shared.invalidateAll()
        let session = MockURLProtocol.makeMockSession()

        MockURLProtocol.setRequestHandler(for: session) { request in
            let url = try #require(request.url)
            let bodyData = try LibraryRequestTestSupport.bodyData(from: request)
            let body = try #require(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
            let payload: [String: Any] = switch body["browseId"] as? String {
            case "FEmusic_library_landing":
                Self.libraryAlbumsPagePayload(
                    albumID: "MPREPREVIEW",
                    title: "Preview Album",
                    nextPage: nil
                )
            case "FEmusic_liked_albums":
                Self.libraryAlbumsPagePayload(
                    albumID: "MPREDEDICATED",
                    title: "Dedicated Album",
                    nextPage: nil
                )
            default:
                [:]
            }

            let data = try JSONSerialization.data(withJSONObject: payload)
            let response = try #require(
                HTTPURLResponse(
                    url: url,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )
            )
            return (response, data)
        }
        defer { MockURLProtocol.reset(session: session) }

        let client = try await Self.makeAuthenticatedClient(session: session)
        let content = try await client.getLibraryContent()

        #expect(content.albums.map(\.id) == ["MPREDEDICATED"])
        #expect(content.albumsSource == .dedicated)
    }

    @Test("Library content paginates shelf-based saved album responses")
    func libraryContentPaginatesShelfBasedAlbums() async throws {
        APICache.shared.invalidateAll()
        let session = MockURLProtocol.makeMockSession()

        MockURLProtocol.setRequestHandler(for: session) { request in
            let url = try #require(request.url)
            let bodyData = try LibraryRequestTestSupport.bodyData(from: request)
            let body = try #require(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
            let payload: [String: Any] = if body["continuation"] as? String == "albums-page-2" {
                Self.libraryAlbumsShelfContinuationPayload(
                    albumID: "MPRESHELFB",
                    title: "Shelf Album B"
                )
            } else if body["browseId"] as? String == "FEmusic_liked_albums" {
                Self.libraryAlbumsShelfPagePayload(
                    albumID: "MPRESHELFA",
                    title: "Shelf Album A",
                    nextPage: "albums-page-2"
                )
            } else {
                [:]
            }

            let data = try JSONSerialization.data(withJSONObject: payload)
            let response = try #require(
                HTTPURLResponse(
                    url: url,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )
            )
            return (response, data)
        }
        defer { MockURLProtocol.reset(session: session) }

        let client = try await Self.makeAuthenticatedClient(session: session)
        let content = try await client.getLibraryContent()

        #expect(content.albums.map(\.id) == ["MPRESHELFA", "MPRESHELFB"])
        #expect(content.albumsSource == .dedicated)
    }

    @Test("Library content consumes independent album continuation chains")
    func libraryContentConsumesIndependentAlbumContinuations() async throws {
        APICache.shared.invalidateAll()
        let session = MockURLProtocol.makeMockSession()

        MockURLProtocol.setRequestHandler(for: session) { request in
            let url = try #require(request.url)
            let bodyData = try LibraryRequestTestSupport.bodyData(from: request)
            let body = try #require(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
            let payload: [String: Any] = switch body["continuation"] as? String {
            case "shelf-one-next":
                Self.libraryAlbumsShelfContinuationPayload(
                    albumID: "MPRESHELFONECONTINUED",
                    title: "Shelf One Continued"
                )
            case "shelf-two-next":
                Self.libraryAlbumsShelfContinuationPayload(
                    albumID: "MPRESHELFTWOCONTINUED",
                    title: "Shelf Two Continued"
                )
            default:
                if body["browseId"] as? String == "FEmusic_liked_albums" {
                    Self.libraryAlbumsMultipleShelfPagePayload()
                } else {
                    [:]
                }
            }

            let data = try JSONSerialization.data(withJSONObject: payload)
            let response = try #require(
                HTTPURLResponse(
                    url: url,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )
            )
            return (response, data)
        }
        defer { MockURLProtocol.reset(session: session) }

        let client = try await Self.makeAuthenticatedClient(session: session)
        let content = try await client.getLibraryContent()

        #expect(Set(content.albums.map(\.id)) == Set([
            "MPRESHELFONE",
            "MPRESHELFTWO",
            "MPRESHELFONECONTINUED",
            "MPRESHELFTWOCONTINUED",
        ]))
        #expect(content.albumsSource == .dedicated)
    }

    @Test("Library content marks landing albums as fallback when the dedicated request fails")
    func libraryContentMarksAlbumFallbackAfterDedicatedFailure() async throws {
        APICache.shared.invalidateAll()
        let session = MockURLProtocol.makeMockSession()

        MockURLProtocol.setRequestHandler(for: session) { request in
            let url = try #require(request.url)
            let bodyData = try LibraryRequestTestSupport.bodyData(from: request)
            let body = try #require(
                JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
            )
            let browseID = body["browseId"] as? String
            let statusCode = browseID == "FEmusic_liked_albums" ? 400 : 200
            let payload: [String: Any] = if browseID == "FEmusic_library_landing" {
                Self.libraryAlbumsPagePayload(
                    albumID: "MPREFALLBACK",
                    title: "Fallback Album",
                    nextPage: nil
                )
            } else {
                [:]
            }

            let data = try JSONSerialization.data(withJSONObject: payload)
            let response = try #require(
                HTTPURLResponse(
                    url: url,
                    statusCode: statusCode,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )
            )
            return (response, data)
        }
        defer { MockURLProtocol.reset(session: session) }

        let primaryAccountScope = FavoritesManager.accountScopeID(
            ownerID: "primary-owner",
            accountID: "primary"
        )
        let client = try await Self.makeAuthenticatedClient(session: session)
        client.accountScopeProvider = { primaryAccountScope }
        let content = try await client.getLibraryContent()

        #expect(content.albums.map(\.id) == ["MPREFALLBACK"])
        #expect(content.albumsSource == .landingFallback)
        #expect(content.accountScope == primaryAccountScope)
    }

    @Test("Library content treats a recognized empty saved-albums page as authoritative")
    func libraryContentTreatsRecognizedEmptyAlbumsAsAuthoritative() async throws {
        APICache.shared.invalidateAll()
        let session = MockURLProtocol.makeMockSession()

        MockURLProtocol.setRequestHandler(for: session) { request in
            let url = try #require(request.url)
            let bodyData = try LibraryRequestTestSupport.bodyData(from: request)
            let body = try #require(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
            let browseID = body["browseId"] as? String
            let payload: [String: Any] = if browseID == "FEmusic_library_landing" {
                Self.libraryAlbumsPagePayload(
                    albumID: "MPREFALLBACK",
                    title: "Fallback Album",
                    nextPage: nil
                )
            } else if browseID == "FEmusic_liked_albums" {
                Self.emptyLibraryAlbumsPagePayload(nextPage: nil)
            } else {
                [:]
            }

            let data = try JSONSerialization.data(withJSONObject: payload)
            let response = try #require(
                HTTPURLResponse(
                    url: url,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )
            )
            return (response, data)
        }
        defer { MockURLProtocol.reset(session: session) }

        let client = try await Self.makeAuthenticatedClient(session: session)
        let content = try await client.getLibraryContent()

        #expect(content.albums.isEmpty)
        #expect(content.albumsSource == .dedicated)
    }

    @Test("Library content keeps empty incomplete pagination non-authoritative")
    func libraryContentKeepsEmptyIncompletePaginationNonAuthoritative() async throws {
        APICache.shared.invalidateAll()
        let session = MockURLProtocol.makeMockSession()

        MockURLProtocol.setRequestHandler(for: session) { request in
            let url = try #require(request.url)
            let bodyData = try LibraryRequestTestSupport.bodyData(from: request)
            let body = try #require(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
            let payload: [String: Any]
            let statusCode: Int
            if body["continuation"] != nil {
                payload = [:]
                statusCode = 400
            } else if let browseID = body["browseId"] as? String {
                switch browseID {
                case "FEmusic_library_landing":
                    payload = Self.libraryAlbumsPagePayload(
                        albumID: "MPREFALLBACK",
                        title: "Fallback Album",
                        nextPage: nil
                    )
                case "FEmusic_liked_albums":
                    payload = Self.emptyLibraryAlbumsPagePayload(nextPage: "albums-page-2")
                default:
                    payload = [:]
                }
                statusCode = 200
            } else {
                payload = [:]
                statusCode = 400
            }

            let data = try JSONSerialization.data(withJSONObject: payload)
            let response = try #require(
                HTTPURLResponse(
                    url: url,
                    statusCode: statusCode,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )
            )
            return (response, data)
        }
        defer { MockURLProtocol.reset(session: session) }

        let client = try await Self.makeAuthenticatedClient(session: session)
        let content = try await client.getLibraryContent()

        #expect(content.albums.map(\.id) == ["MPREFALLBACK"])
        #expect(content.albumsSource == .partial)
    }

    @Test("Library content follows continuations from an unrecognized empty first page")
    func libraryContentFollowsContinuationFromUnrecognizedFirstPage() async throws {
        APICache.shared.invalidateAll()
        let session = MockURLProtocol.makeMockSession()
        let recorder = LibraryRequestRecorder()

        MockURLProtocol.setRequestHandler(for: session) { request in
            let url = try #require(request.url)
            let bodyData = try LibraryRequestTestSupport.bodyData(from: request)
            let body = try #require(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
            let payload: [String: Any]
            if let continuation = body["continuation"] as? String {
                recorder.appendCursor(continuation)
                payload = Self.libraryAlbumsContinuationPayload(
                    albumID: "MPREFROMCONTINUATION",
                    title: "Continuation Album",
                    nextPage: nil
                )
            } else if let browseID = body["browseId"] as? String {
                switch browseID {
                case "FEmusic_library_landing":
                    payload = Self.libraryAlbumsPagePayload(
                        albumID: "MPREFALLBACK",
                        title: "Fallback Album",
                        nextPage: nil
                    )
                case "FEmusic_liked_albums":
                    payload = Self.unrecognizedLibraryAlbumsPagePayload(nextPage: "albums-page-2")
                default:
                    payload = [:]
                }
            } else {
                payload = [:]
            }

            let data = try JSONSerialization.data(withJSONObject: payload)
            let response = try #require(
                HTTPURLResponse(
                    url: url,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )
            )
            return (response, data)
        }
        defer { MockURLProtocol.reset(session: session) }

        let client = try await Self.makeAuthenticatedClient(session: session)
        let content = try await client.getLibraryContent()

        #expect(content.albums.map(\.id) == ["MPREFROMCONTINUATION", "MPREFALLBACK"])
        #expect(content.albumsSource == .partial)
        #expect(recorder.cursors == ["albums-page-2"])
    }

    @Test("Library content marks failed album pagination as partial")
    func libraryContentMarksFailedAlbumPaginationAsPartial() async throws {
        APICache.shared.invalidateAll()
        let session = MockURLProtocol.makeMockSession()

        MockURLProtocol.setRequestHandler(for: session) { request in
            let url = try #require(request.url)
            let bodyData = try LibraryRequestTestSupport.bodyData(from: request)
            let body = try #require(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
            let payload: [String: Any]
            let statusCode: Int
            if let continuation = body["continuation"] as? String {
                switch continuation {
                case "albums-page-2":
                    payload = Self.libraryAlbumsContinuationPayload(
                        albumID: "MPREPARTIALB",
                        title: "Partial Album B",
                        nextPage: "albums-page-3"
                    )
                    statusCode = 200
                default:
                    payload = [:]
                    statusCode = 400
                }
            } else if let browseID = body["browseId"] as? String {
                switch browseID {
                case "FEmusic_library_landing":
                    payload = Self.libraryAlbumsPagePayload(
                        albumID: "MPREFALLBACK",
                        title: "Fallback Album",
                        nextPage: nil
                    )
                    statusCode = 200
                case "FEmusic_liked_albums":
                    payload = Self.libraryAlbumsPagePayload(
                        albumID: "MPREPARTIALA",
                        title: "Partial Album A",
                        nextPage: "albums-page-2"
                    )
                    statusCode = 200
                default:
                    payload = [:]
                    statusCode = 200
                }
            } else {
                payload = [:]
                statusCode = 400
            }

            let data = try JSONSerialization.data(withJSONObject: payload)
            let response = try #require(
                HTTPURLResponse(
                    url: url,
                    statusCode: statusCode,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )
            )
            return (response, data)
        }
        defer { MockURLProtocol.reset(session: session) }

        let client = try await Self.makeAuthenticatedClient(session: session)
        let content = try await client.getLibraryContent()

        #expect(content.albums.map(\.id) == [
            "MPREPARTIALA",
            "MPREPARTIALB",
            "MPREFALLBACK",
        ])
        #expect(content.albumsSource == .partial)
    }

    @Test("Library content propagates initial saved-albums cancellation")
    func libraryContentPropagatesInitialAlbumCancellation() async throws {
        APICache.shared.invalidateAll()
        let session = MockURLProtocol.makeMockSession()

        MockURLProtocol.setRequestHandler(for: session) { request in
            let url = try #require(request.url)
            let bodyData = try LibraryRequestTestSupport.bodyData(from: request)
            let body = try #require(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
            if body["browseId"] as? String == "FEmusic_liked_albums" {
                throw URLError(.cancelled)
            }

            let response = try #require(HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            ))
            return (response, Data("{}".utf8))
        }
        defer { MockURLProtocol.reset(session: session) }

        let client = try await Self.makeAuthenticatedClient(session: session)
        await #expect(throws: CancellationError.self) {
            try await client.getLibraryContent()
        }
    }

    @Test("Library content propagates saved-albums continuation cancellation")
    func libraryContentPropagatesAlbumContinuationCancellation() async throws {
        APICache.shared.invalidateAll()
        let session = MockURLProtocol.makeMockSession()

        MockURLProtocol.setRequestHandler(for: session) { request in
            let url = try #require(request.url)
            let bodyData = try LibraryRequestTestSupport.bodyData(from: request)
            let body = try #require(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
            if body["continuation"] != nil {
                throw URLError(.cancelled)
            }

            let payload: [String: Any] = if body["browseId"] as? String == "FEmusic_liked_albums" {
                Self.libraryAlbumsPagePayload(
                    albumID: "MPRECANCEL",
                    title: "Cancellation Album",
                    nextPage: "cancelled-page"
                )
            } else {
                [:]
            }
            let response = try #require(HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            ))
            return try (response, JSONSerialization.data(withJSONObject: payload))
        }
        defer { MockURLProtocol.reset(session: session) }

        let client = try await Self.makeAuthenticatedClient(session: session)
        await #expect(throws: CancellationError.self) {
            try await client.getLibraryContent()
        }
    }
}

extension YTMusicClientLibraryRequestTests {
    @Test("A create says it's going out only once its headers are ready")
    func createSaysWhenItGoesOut() async throws {
        let session = MockURLProtocol.makeMockSession()
        let requests = LockedCounter()
        // A success answer that isn't JSON.
        MockURLProtocol.setRequestHandler(for: session) { request in
            requests.increment()
            return try (Self.jsonResponse(for: request), Data("not json".utf8))
        }
        defer { MockURLProtocol.reset(session: session) }

        // Without the session's cookies there are no headers: nothing goes out.
        for (hasCookies, expected) in [(false, 0), (true, 1)] {
            let client = try await Self.makeAuthenticatedClient(session: session, hasCookies: hasCookies)
            let sends = LockedCounter()
            await #expect(throws: (any Error).self) {
                _ = try await client.createPlaylist(
                    title: "Road Trip",
                    description: nil,
                    privacyStatus: .private,
                    videoIds: ["old"],
                    willSend: { sends.increment() }
                )
            }
            #expect(sends.count == expected)
            #expect(requests.count == expected)
        }
    }

    @Test("Creating a playlist and adding to one are sent once, even when the response is lost")
    func playlistAdditionsAreNotRetried() async throws {
        let session = MockURLProtocol.makeMockSession()
        let requests = LockedCounter()
        MockURLProtocol.setRequestHandler(for: session) { _ in
            requests.increment()
            throw URLError(.timedOut)
        }
        defer { MockURLProtocol.reset(session: session) }

        let client = try await Self.makeAuthenticatedClient(session: session)
        await #expect(throws: (any Error).self) {
            _ = try await client.createPlaylist(title: "Road Trip", description: nil, privacyStatus: .private, videoIds: ["old"])
        }
        #expect(requests.count == 1)

        await #expect(throws: (any Error).self) {
            try await client.addSongToPlaylist(videoId: "old", playlistId: "PLroadtrip")
        }
        #expect(requests.count == 2)
    }

    @Test("Following and leaving a podcast send its playlist ID")
    func podcastRequestsSendPlaylistID() async throws {
        let session = MockURLProtocol.makeMockSession()
        nonisolated(unsafe) var sent: [String] = []
        MockURLProtocol.setRequestHandler(for: session) { request in
            let bodyData = try LibraryRequestTestSupport.bodyData(from: request)
            let body = try #require(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
            let target = try #require(body["target"] as? [String: String])
            sent.append("\(request.url?.path ?? "") \(target["playlistId"] ?? "")")
            return try (Self.jsonResponse(for: request), Data("{}".utf8))
        }
        defer { MockURLProtocol.reset(session: session) }

        let client = try await Self.makeAuthenticatedClient(session: session)
        try await client.subscribeToPodcast(showId: "MPSPPLXz2p9abc123")
        try await client.unsubscribeFromPodcast(showId: "MPSPPLXz2p9abc123")

        #expect(sent == [
            "/youtubei/v1/like/like PLXz2p9abc123",
            "/youtubei/v1/like/removelike PLXz2p9abc123",
        ])
    }

    @Test("A podcast ID that has no playlist ID is refused before anything is sent", arguments: ["MPSPP", "MPSPPX123"])
    func invalidPodcastIDIsNotSent(showId: String) async throws {
        let session = MockURLProtocol.makeMockSession()
        let requests = LockedCounter()
        MockURLProtocol.setRequestHandler(for: session) { request in
            requests.increment()
            return try (Self.jsonResponse(for: request), Data("{}".utf8))
        }
        defer { MockURLProtocol.reset(session: session) }

        let client = try await Self.makeAuthenticatedClient(session: session)
        await #expect(throws: YTMusicError.self) {
            try await client.subscribeToPodcast(showId: showId)
        }
        await #expect(throws: YTMusicError.self) {
            try await client.unsubscribeFromPodcast(showId: showId)
        }
        #expect(requests.isEmpty)
    }

    @Test("An artist's song keeps its other details when its duration is filled in")
    func artistSongKeepsDetailsWithDuration() async throws {
        APICache.shared.invalidateAll()
        let session = MockURLProtocol.makeMockSession()
        MockURLProtocol.setRequestHandler(for: session) { request in
            let isQueue = request.url?.path.hasSuffix("music/get_queue") == true
            let payload = isQueue ? Self.queuePayload(videoId: "song", length: "3:05") : Self.artistPayload(videoId: "song")
            return try (Self.jsonResponse(for: request), JSONSerialization.data(withJSONObject: payload))
        }
        defer { MockURLProtocol.reset(session: session) }

        let client = try await Self.makeAuthenticatedClient(session: session)
        let artist = try await client.getArtist(id: "UCartist")
        let song = try #require(artist.songs.first)

        #expect(song.duration == 185)
        #expect(song.isExplicit == true)
        #expect(!song.isPlayable)
    }
}

private extension YTMusicClientLibraryRequestTests {
    static func makeAuthenticatedClient(
        session: URLSession,
        hasCookies: Bool = true
    ) async throws -> YTMusicClient {
        let webKitManager = WebKitManager.makeTestInstance()
        if hasCookies {
            let cookie = try #require(HTTPCookie(properties: [
                .name: WebKitManager.fallbackAuthCookieName,
                .value: "test-cookie",
                .domain: ".youtube.com",
                .path: "/",
            ]))
            await webKitManager.dataStore.httpCookieStore.setCookie(cookie)
        }

        let authService = AuthService(webKitManager: webKitManager)
        authService.completeLogin(sapisid: "test-cookie")
        return YTMusicClient(
            authService: authService,
            webKitManager: webKitManager,
            session: session
        )
    }

    // swiftlint:disable:next modifier_order
    private nonisolated static func jsonResponse(for request: URLRequest) throws -> HTTPURLResponse {
        let url = try #require(request.url)
        return try #require(HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        ))
    }

    // An artist page whose one song is explicit, greyed out, and has no duration.
    // swiftlint:disable:next modifier_order
    private nonisolated static func artistPayload(videoId: String) -> [String: Any] {
        let song: [String: Any] = [
            "playlistItemData": ["videoId": videoId],
            "musicItemRendererDisplayPolicy": "MUSIC_ITEM_RENDERER_DISPLAY_POLICY_GREY_OUT",
            "badges": [["musicInlineBadgeRenderer": ["icon": ["iconType": "MUSIC_EXPLICIT_BADGE"]]]],
        ]
        let shelf: [String: Any] = ["contents": [["musicResponsiveListItemRenderer": song]]]
        let sections: [String: Any] = ["sectionListRenderer": ["contents": [["musicShelfRenderer": shelf]]]]
        return ["contents": ["singleColumnBrowseResultsRenderer": ["tabs": [["tabRenderer": ["content": sections]]]]]]
    }

    // swiftlint:disable:next modifier_order
    private nonisolated static func queuePayload(videoId: String, length: String) -> [String: Any] {
        let renderer: [String: Any] = ["videoId": videoId, "lengthText": ["runs": [["text": length]]]]
        return ["queueDatas": [["content": ["playlistPanelVideoRenderer": renderer]]]]
    }

    // swiftlint:disable:next modifier_order
    private nonisolated static func libraryAlbumsPagePayload(
        albumID: String,
        title: String,
        nextPage: String?
    ) -> [String: Any] {
        var gridRenderer: [String: Any] = [
            "items": [Self.libraryAlbumItem(id: albumID, title: title)],
        ]
        if let nextPage {
            gridRenderer["continuations"] = [[
                "nextContinuationData": ["continuation": nextPage],
            ]]
        }

        return [
            "contents": [
                "singleColumnBrowseResultsRenderer": [
                    "tabs": [[
                        "tabRenderer": [
                            "content": [
                                "sectionListRenderer": [
                                    "contents": [["gridRenderer": gridRenderer]],
                                ],
                            ],
                        ],
                    ]],
                ],
            ],
        ]
    }

    // swiftlint:disable:next modifier_order
    private nonisolated static func libraryAlbumsMultipleShelfPagePayload() -> [String: Any] {
        [
            "contents": [
                "singleColumnBrowseResultsRenderer": [
                    "tabs": [[
                        "tabRenderer": [
                            "content": [
                                "sectionListRenderer": [
                                    "contents": [
                                        [
                                            "musicShelfRenderer": [
                                                "contents": [
                                                    self.libraryResponsiveAlbumItem(
                                                        id: "MPRESHELFONE",
                                                        title: "Shelf One"
                                                    ),
                                                ],
                                                "continuations": [[
                                                    "nextContinuationData": [
                                                        "continuation": "shelf-one-next",
                                                    ],
                                                ]],
                                            ],
                                        ],
                                        [
                                            "musicShelfRenderer": [
                                                "contents": [
                                                    self.libraryResponsiveAlbumItem(
                                                        id: "MPRESHELFTWO",
                                                        title: "Shelf Two"
                                                    ),
                                                ],
                                                "continuations": [[
                                                    "nextContinuationData": [
                                                        "continuation": "shelf-two-next",
                                                    ],
                                                ]],
                                            ],
                                        ],
                                    ],
                                ],
                            ],
                        ],
                    ]],
                ],
            ],
        ]
    }

    // swiftlint:disable:next modifier_order
    private nonisolated static func libraryAlbumsShelfPagePayload(
        albumID: String,
        title: String,
        nextPage: String?
    ) -> [String: Any] {
        var shelfRenderer: [String: Any] = [
            "contents": [Self.libraryResponsiveAlbumItem(id: albumID, title: title)],
        ]
        if let nextPage {
            shelfRenderer["continuations"] = [[
                "nextContinuationData": ["continuation": nextPage],
            ]]
        }

        return [
            "contents": [
                "singleColumnBrowseResultsRenderer": [
                    "tabs": [[
                        "tabRenderer": [
                            "content": [
                                "sectionListRenderer": [
                                    "contents": [["musicShelfRenderer": shelfRenderer]],
                                ],
                            ],
                        ],
                    ]],
                ],
            ],
        ]
    }

    // swiftlint:disable:next modifier_order
    private nonisolated static func libraryAlbumsShelfContinuationPayload(
        albumID: String,
        title: String
    ) -> [String: Any] {
        [
            "continuationContents": [
                "musicShelfContinuation": [
                    "contents": [self.libraryResponsiveAlbumItem(id: albumID, title: title)],
                ],
            ],
        ]
    }

    // swiftlint:disable:next modifier_order
    private nonisolated static func emptyLibraryAlbumsPagePayload(nextPage: String?) -> [String: Any] {
        var gridRenderer: [String: Any] = [
            "items": [],
        ]
        if let nextPage {
            gridRenderer["continuations"] = [[
                "nextContinuationData": ["continuation": nextPage],
            ]]
        }

        return [
            "contents": [
                "singleColumnBrowseResultsRenderer": [
                    "tabs": [[
                        "tabRenderer": [
                            "content": [
                                "sectionListRenderer": [
                                    "contents": [["gridRenderer": gridRenderer]],
                                ],
                            ],
                        ],
                    ]],
                ],
            ],
            "responseContext": [
                "serviceTrackingParams": [[
                    "params": [
                        [
                            "key": "logged_in",
                            "value": "1",
                        ],
                        [
                            "key": "browse_id",
                            "value": "FEmusic_liked_albums",
                        ],
                    ],
                ]],
            ],
        ]
    }

    // swiftlint:disable:next modifier_order
    private nonisolated static func unrecognizedLibraryAlbumsPagePayload(nextPage: String) -> [String: Any] {
        [
            "contents": [
                "singleColumnBrowseResultsRenderer": [
                    "tabs": [[
                        "tabRenderer": [
                            "content": [
                                "sectionListRenderer": [
                                    "contents": [[
                                        "gridRenderer": [
                                            "items": [[
                                                "musicTwoRowItemRenderer": [
                                                    "title": ["runs": [["text": "Unsupported Promo"]]],
                                                ],
                                            ]],
                                            "continuations": [[
                                                "nextContinuationData": ["continuation": nextPage],
                                            ]],
                                        ],
                                    ]],
                                ],
                            ],
                        ],
                    ]],
                ],
            ],
        ]
    }

    // swiftlint:disable:next modifier_order
    private nonisolated static func libraryAlbumsContinuationPayload(
        albumID: String,
        title: String,
        nextPage: String?
    ) -> [String: Any] {
        var gridContinuation: [String: Any] = [
            "items": [Self.libraryAlbumItem(id: albumID, title: title)],
        ]
        if let nextPage {
            gridContinuation["continuations"] = [[
                "nextContinuationData": ["continuation": nextPage],
            ]]
        }

        return [
            "continuationContents": [
                "gridContinuation": gridContinuation,
            ],
        ]
    }

    // swiftlint:disable:next modifier_order
    private nonisolated static func libraryResponsiveAlbumItem(id: String, title: String) -> [String: Any] {
        [
            "musicResponsiveListItemRenderer": [
                "navigationEndpoint": [
                    "browseEndpoint": [
                        "browseId": id,
                        "browseEndpointContextSupportedConfigs": [
                            "browseEndpointContextMusicConfig": [
                                "pageType": "MUSIC_PAGE_TYPE_ALBUM",
                            ],
                        ],
                    ],
                ],
                "flexColumns": [
                    [
                        "musicResponsiveListItemFlexColumnRenderer": [
                            "text": ["runs": [["text": title]]],
                        ],
                    ],
                    [
                        "musicResponsiveListItemFlexColumnRenderer": [
                            "text": [
                                "runs": [
                                    ["text": "Album"],
                                    ["text": " • "],
                                    ["text": "Test Artist"],
                                    ["text": " • "],
                                    ["text": "2026"],
                                ],
                            ],
                        ],
                    ],
                ],
            ],
        ]
    }

    // swiftlint:disable:next modifier_order
    private nonisolated static func libraryAlbumItem(id: String, title: String) -> [String: Any] {
        [
            "musicTwoRowItemRenderer": [
                "title": ["runs": [["text": title]]],
                "subtitle": [
                    "runs": [
                        ["text": "Album"],
                        ["text": " • "],
                        ["text": "Test Artist"],
                        ["text": " • "],
                        ["text": "2026"],
                    ],
                ],
                "navigationEndpoint": [
                    "browseEndpoint": [
                        "browseId": id,
                        "browseEndpointContextSupportedConfigs": [
                            "browseEndpointContextMusicConfig": [
                                "pageType": "MUSIC_PAGE_TYPE_ALBUM",
                            ],
                        ],
                    ],
                ],
            ],
        ]
    }
}

// MARK: - LibraryRequestTestSupport

private enum LibraryRequestTestSupport {
    /// URLSession may bridge `httpBody` to a stream before URLProtocol observes the request.
    static func bodyData(from request: URLRequest) throws -> Data {
        if let body = request.httpBody {
            return body
        }

        guard let stream = request.httpBodyStream else {
            throw YTMusicError.parseError(message: "Request body was missing")
        }

        stream.open()
        defer { stream.close() }

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count < 0 {
                throw stream.streamError ?? YTMusicError.parseError(message: "Request body could not be read")
            }
            if count == 0 {
                return data
            }
            data.append(buffer, count: count)
        }
    }
}

// MARK: - LibraryRequestRecorder

private final class LibraryRequestRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storedBrowseIDs: [String] = []
    private var storedCursors: [String] = []

    var browseIDs: [String] {
        self.lock.withLock { self.storedBrowseIDs }
    }

    var cursors: [String] {
        self.lock.withLock { self.storedCursors }
    }

    func appendBrowseID(_ browseID: String) {
        self.lock.withLock {
            self.storedBrowseIDs.append(browseID)
        }
    }

    func appendCursor(_ cursor: String) {
        self.lock.withLock {
            self.storedCursors.append(cursor)
        }
    }
}
