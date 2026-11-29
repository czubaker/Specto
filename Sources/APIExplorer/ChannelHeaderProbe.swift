import Foundation

// MARK: - Channel header probe

/// `channel-header <channelId>` (with `--youtube`): what Specto's channel page
/// header reads, all read-only. The `browse` header (banner, verified mark,
/// metadata rows, description preview, first link, About tokens, the
/// Subscribe button's type), the About panel behind its token, and the
/// subscription and notification bell from the watch page of one of the
/// channel's own videos, which is where Specto reads them. Signed out, the
/// subscription reads as not subscribed and there is no bell. Link targets,
/// tokens and params are summarized, never printed.
func exploreChannelHeader(channelId: String) async {
    print("📺 Channel header for \(channelId)")
    do {
        let (page, status) = try await makeRequest(
            endpoint: "browse",
            body: ["browseId": channelId],
            authenticated: hasUsableAuthMaterial()
        )
        print("   browse: HTTP \(status)")
        let header = (
            ((page["header"] as? [String: Any])?["pageHeaderRenderer"] as? [String: Any])?["content"]
                as? [String: Any]
        )?["pageHeaderViewModel"] as? [String: Any]
        guard let header else {
            print("   ❌ No pageHeaderRenderer.content.pageHeaderViewModel; header keys: \((page["header"] as? [String: Any])?.keys.sorted() ?? [])")
            return
        }
        print("   header keys: \(header.keys.sorted().joined(separator: ", "))")

        let title = ((header["title"] as? [String: Any])?["dynamicTextViewModel"] as? [String: Any])?["text"] as? [String: Any]
        let badges = channelHeaderImageNames(in: title?["attachmentRuns"] as Any)
        print("   name: \(title?["content"] as? String ?? "?")  badges: \(badges.isEmpty ? "none" : badges.joined(separator: ", "))")

        let banner = ((header["banner"] as? [String: Any])?["imageBannerViewModel"] as? [String: Any])?["image"] as? [String: Any]
        let bannerWidths = (banner?["sources"] as? [[String: Any]] ?? []).compactMap { $0["width"] as? Int }
        print("   banner: \(bannerWidths.isEmpty ? "none" : "widths \(bannerWidths)")")

        let rows = ((header["metadata"] as? [String: Any])?["contentMetadataViewModel"] as? [String: Any])?["metadataRows"]
            as? [[String: Any]] ?? []
        for (index, row) in rows.enumerated() {
            let parts = (row["metadataParts"] as? [[String: Any]] ?? []).compactMap {
                ($0["text"] as? [String: Any])?["content"] as? String
            }
            print("   metadata row \(index): \(parts)")
        }

        let description = (header["description"] as? [String: Any])?["descriptionPreviewViewModel"] as? [String: Any]
        let preview = (description?["description"] as? [String: Any])?["content"] as? String
        print("   description preview: \(preview.map { "\($0.count) characters" } ?? "none"), more: \((description?["truncationText"] as? [String: Any])?["content"] as? String ?? "none")")
        let descriptionToken = channelHeaderFirstToken(in: description as Any)
        print("   About token on the description: \(descriptionToken == nil ? "no" : "yes")")

        let attribution = (header["attribution"] as? [String: Any])?["attributionViewModel"] as? [String: Any]
        let linkText = (attribution?["text"] as? [String: Any])?["content"] as? String
        let suffix = (attribution?["suffix"] as? [String: Any])?["content"] as? String
        print("   first link: \(linkText?.trimmingCharacters(in: .whitespaces) ?? "none")  more: \(suffix ?? "none")")

        let actions = ((header["actions"] as? [String: Any])?["flexibleActionsViewModel"] as? [String: Any])?["actionsRows"]
            as? [[String: Any]] ?? []
        let actionKinds = actions.flatMap { ($0["actions"] as? [[String: Any]] ?? []).flatMap(\.keys) }
        print("   actions: \(actionKinds)")

        if let token = descriptionToken ?? channelHeaderFirstToken(in: attribution as Any) {
            let (about, aboutStatus) = try await makeRequest(
                endpoint: "browse",
                body: ["continuation": token],
                authenticated: hasUsableAuthMaterial()
            )
            print("   About panel: HTTP \(aboutStatus)")
            if let viewModel = channelHeaderFirstDictionary(named: "aboutChannelViewModel", in: about) {
                print("     keys: \(viewModel.keys.sorted().joined(separator: ", "))")
                let links = viewModel["links"] as? [[String: Any]] ?? []
                let titles = links.compactMap {
                    (($0["channelExternalLinkViewModel"] as? [String: Any])?["title"] as? [String: Any])?["content"] as? String
                }
                print("     links: \(titles)")
                for key in ["subscriberCountText", "videoCountText", "viewCountText", "country", "displayCanonicalChannelUrl"] {
                    print("     \(key): \(viewModel[key] as? String ?? "none")")
                }
                print("     joinedDateText: \((viewModel["joinedDateText"] as? [String: Any])?["content"] as? String ?? "none")")
            } else {
                print("     ❌ No aboutChannelViewModel")
            }
        }

        // The subscription, from one of the channel's own videos.
        guard let videoId = channelHeaderFirstVideoId(in: page["contents"] as Any) else {
            print("   No landing-tab video to read the subscription from")
            return
        }
        let (watch, watchStatus) = try await makeRequest(
            endpoint: "next",
            body: ["videoId": videoId],
            authenticated: actionNeedsAuthentication("next")
        )
        print("   next (one of the channel's videos): HTTP \(watchStatus)")
        guard let subscribe = channelHeaderFirstDictionary(named: "subscribeButtonRenderer", in: watch) else {
            print("     ❌ No subscribeButtonRenderer")
            return
        }
        let owner = subscribe["channelId"] as? String
        print("     channel matches: \(owner == channelId ? "yes" : "no (\(owner ?? "none"))")")
        print("     subscribed: \((subscribe["subscribed"] as? Bool).map { "\($0)" } ?? "missing")")
        let bell = channelHeaderFirstDictionary(named: "subscriptionNotificationToggleButtonRenderer", in: subscribe)
        let items = channelHeaderMenuItems(in: bell as Any)
        if items.isEmpty {
            print("     bell: none")
        } else {
            for item in items {
                print("     bell option: \(item)")
            }
        }
    } catch {
        print("❌ Error: \(error.localizedDescription)")
    }
}

private func channelHeaderImageNames(in value: Any) -> [String] {
    if let dict = value as? [String: Any] {
        var names = (dict["imageName"] as? String).map { [$0] } ?? []
        for nested in dict.values {
            names += channelHeaderImageNames(in: nested)
        }
        return names
    }
    if let array = value as? [Any] {
        return array.flatMap { channelHeaderImageNames(in: $0) }
    }
    return []
}

private func channelHeaderFirstToken(in value: Any) -> String? {
    if let dict = value as? [String: Any] {
        if let token = (dict["continuationCommand"] as? [String: Any])?["token"] as? String {
            return token
        }
        for nested in dict.values {
            if let token = channelHeaderFirstToken(in: nested) {
                return token
            }
        }
    } else if let array = value as? [Any] {
        for element in array {
            if let token = channelHeaderFirstToken(in: element) {
                return token
            }
        }
    }
    return nil
}

private func channelHeaderFirstDictionary(named key: String, in value: Any) -> [String: Any]? {
    if let dict = value as? [String: Any] {
        if let found = dict[key] as? [String: Any] {
            return found
        }
        for nested in dict.values {
            if let found = channelHeaderFirstDictionary(named: key, in: nested) {
                return found
            }
        }
    } else if let array = value as? [Any] {
        for element in array {
            if let found = channelHeaderFirstDictionary(named: key, in: element) {
                return found
            }
        }
    }
    return nil
}

/// The first `watchEndpoint` or `reelWatchEndpoint` video in the landing tab.
private func channelHeaderFirstVideoId(in value: Any) -> String? {
    if let dict = value as? [String: Any] {
        for key in ["watchEndpoint", "reelWatchEndpoint"] {
            if let videoId = (dict[key] as? [String: Any])?["videoId"] as? String {
                return videoId
            }
        }
        for nested in dict.values {
            if let videoId = channelHeaderFirstVideoId(in: nested) {
                return videoId
            }
        }
    } else if let array = value as? [Any] {
        for element in array {
            if let videoId = channelHeaderFirstVideoId(in: element) {
                return videoId
            }
        }
    }
    return nil
}

/// The bell menu's items: label, icon, selected, and whether it has params.
private func channelHeaderMenuItems(in value: Any) -> [String] {
    if let dict = value as? [String: Any] {
        if let item = dict["menuServiceItemRenderer"] as? [String: Any] {
            let text = item["text"] as? [String: Any]
            let label = text?["simpleText"] as? String
                ?? (text?["runs"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined()
                ?? "?"
            let icon = (item["icon"] as? [String: Any])?["iconType"] as? String ?? "?"
            let hasParams = channelHeaderFirstDictionary(named: "modifyChannelNotificationPreferenceEndpoint", in: item) != nil
            return ["\(label) [\(icon)] selected=\(item["isSelected"] as? Bool ?? false) params=\(hasParams ? "yes" : "no")"]
        }
        return dict.values.flatMap { channelHeaderMenuItems(in: $0) }
    }
    if let array = value as? [Any] {
        return array.flatMap { channelHeaderMenuItems(in: $0) }
    }
    return []
}
