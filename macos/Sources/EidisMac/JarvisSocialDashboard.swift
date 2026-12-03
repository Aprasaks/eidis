import SwiftUI
import Foundation

struct JarvisSocialPost: Identifiable, Decodable, Sendable {
    let id: String
    let caption: String?
    let text: String?
    let message: String?
    let timestamp: String?
    let created_time: String?
    let media_url: String?
    let thumbnail_url: String?
    let full_picture: String?
    let media_type: String?
    let like_count: Int?
    let comments_count: Int?
    var bodyText: String { caption ?? text ?? message ?? "" }
    var dateText: String { timestamp ?? created_time ?? "" }
    var imageURL: URL? {
        JarvisMetaChannels.safeAvatar(thumbnail_url ?? (media_type == "VIDEO" ? nil : media_url) ?? full_picture)
    }
}

struct JarvisSocialPostsResult: Sendable {
    let posts: [JarvisSocialPost]?
    let error: String?
}
