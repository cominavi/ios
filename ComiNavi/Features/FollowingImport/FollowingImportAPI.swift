import Foundation

struct FollowingAccount: Codable, Equatable, Hashable, Sendable {
  let id: String
  let userName: String
  let name: String
  let url: URL
  let profilePicture: URL?
}

struct FollowingImportPayload: Codable, Equatable, Sendable {
  enum Source: String, Codable, Sendable {
    case twitterAPI = "twitterapi.io"
    case cache
  }

  let twitterUserName: String
  let importedAt: Date
  let nextAllowedAt: Date
  let followings: [FollowingAccount]
  let source: Source
}

struct FollowingImportProgress: Codable, Equatable, Sendable {
  static let maximumFollowingCount = 5_000

  let page: Int
  let fetchedCount: Int
  let maximumCount: Int
  let followings: [FollowingAccount]
}

typealias FollowingImportProgressHandler = @Sendable (FollowingImportProgress) async -> Void

enum FollowingImportAPIError: LocalizedError {
  case notLoggedIn
  case invalidResponse
  case server(code: String, message: String, nextAllowedAt: Date?)

  var errorDescription: String? {
    switch self {
    case .notLoggedIn:
      String(localized: "Sign in to ComiNavi to search.", table: "Profile")
    case .invalidResponse:
      String(localized: "The search didn't finish. Try again in a few minutes.", table: "Profile")
    case .server(let code, let message, _):
      if code == "twitter_following_limit_exceeded" {
        String(
          localized: "This account follows more than 5,000 accounts, more than a search can check.",
          table: "Profile"
        )
      } else {
        message
      }
    }
  }
}

protocol FollowingImportServicing: Sendable {
  func importXFollowings(userName: String) async throws -> FollowingImportPayload
  func importXFollowings(
    userName: String,
    onProgress: @escaping FollowingImportProgressHandler
  ) async throws -> FollowingImportPayload
}

extension FollowingImportServicing {
  func importXFollowings(
    userName: String,
    onProgress: @escaping FollowingImportProgressHandler
  ) async throws -> FollowingImportPayload {
    let payload = try await importXFollowings(userName: userName)
    await onProgress(FollowingImportProgress(
      page: payload.followings.isEmpty ? 0 : 1,
      fetchedCount: payload.followings.count,
      maximumCount: FollowingImportProgress.maximumFollowingCount,
      followings: payload.followings
    ))
    return payload
  }
}

extension CominaviServiceClient: FollowingImportServicing {}

struct FollowingImportAPIClient: Sendable {
  private let service: any FollowingImportServicing

  init(service: any FollowingImportServicing = FollowingImportAPIClient.defaultService) {
    self.service = service
  }

  /// The ComiNavi service, or the in-process fake of a Debug scenario.
  static var defaultService: any FollowingImportServicing {
    #if DEBUG
    if let scenario = AppScenario.current { return scenario.followingImport }
    #endif
    return CominaviServiceClient.shared
  }

  func importFollowings(twitterUserName: String) async throws -> FollowingImportPayload {
    try await service.importXFollowings(userName: twitterUserName)
  }

  func importFollowings(
    twitterUserName: String,
    onProgress: @escaping FollowingImportProgressHandler
  ) async throws -> FollowingImportPayload {
    try await service.importXFollowings(
      userName: twitterUserName,
      onProgress: onProgress
    )
  }
}
