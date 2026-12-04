import Foundation

/// Metadata shown to the user in Roon's Extensions settings.
public struct RoonExtension: Sendable {
    public let extensionID: String
    public let displayName: String
    public let displayVersion: String
    public let publisher: String
    public let email: String
    public let website: String?
    public let requiredServices: [String]
    public let optionalServices: [String]

    public init(
        extensionID: String, displayName: String, displayVersion: String,
        publisher: String, email: String, website: String? = nil,
        requiredServices: [String] = ["com.roonlabs.transport:2"],
        optionalServices: [String] = ["com.roonlabs.browse:1", "com.roonlabs.image:1", "com.roonlabs.audioinput:1"]
    ) {
        self.extensionID = extensionID
        self.displayName = displayName
        self.displayVersion = displayVersion
        self.publisher = publisher
        self.email = email
        self.website = website
        // The registry accepts one classification per service. Preserve the caller's ordering.
        var seen = Set<String>()
        self.requiredServices = requiredServices.filter { seen.insert($0).inserted }
        self.optionalServices = optionalServices.filter { seen.insert($0).inserted }
    }

    func registration(token: String?, providedServices: [String]) throws -> Data {
        var fields: [String: Any] = [
            "extension_id": extensionID, "display_name": displayName, "display_version": displayVersion,
            "publisher": publisher, "email": email, "required_services": requiredServices,
            "optional_services": optionalServices, "provided_services": providedServices
        ]
        fields["website"] = website
        fields["token"] = token
        return try JSONSerialization.data(withJSONObject: fields)
    }
}

/// The identity and services returned by the registered Roon server.
public struct RoonCore: Equatable, Sendable {
    public let coreID: String
    public let displayName: String
    public let displayVersion: String?
    public let providedServices: [String]
    /// Host of the connection and HTTP port advertised for services such as artwork.
    public let host: String
    public let httpPort: Int
    /// The extension's host as seen by this Core, when included in registration.
    public let extensionHost: String?
    /// Registration fields as JSON, with the authorization token removed.
    public let registrationMetadata: Data
}

public enum RoonConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    /// Registration was submitted. For a new extension, choose Enable in Roon.
    case registering(coreID: String)
    case connected(RoonCore)
}

/// A MOO response. The body can contain either JSON or raw media.
public struct RoonResponse: Sendable {
    public let name: String
    public let body: Data?
    public let contentType: String?
    /// True for a COMPLETE reply, false for a CONTINUE reply.
    public let isComplete: Bool

    public init(name: String, body: Data? = nil, contentType: String? = nil, isComplete: Bool = true) {
        self.name = name
        self.body = body
        self.contentType = contentType
        self.isComplete = isComplete
    }

    public func requireSuccess() throws {
        guard name == "Success" else { throw RoonClientError.serviceResponse(name) }
    }
}

public enum RoonClientError: Error, Equatable, LocalizedError {
    case invalidEndpoint
    case alreadyConnected
    case disconnected
    case notRegistered
    case invalidRegistration
    case invalidProvidedService(String)
    case invalidSubscription
    case subscriptionOverflow
    case serviceResponse(String)

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint: "Invalid Roon server host or port."
        case .alreadyConnected: "Disconnect the existing Roon session before connecting again."
        case .disconnected: "The Roon connection closed."
        case .notRegistered: "The Roon extension has not completed registration."
        case .invalidRegistration: "The server returned incomplete or inconsistent registration details."
        case let .invalidProvidedService(name): "Invalid or duplicate Roon service: \(name)."
        case .invalidSubscription: "A subscription requires a subscribe_ method and an optional JSON object."
        case .subscriptionOverflow: "Too many unread Roon updates. Subscribe again for a fresh snapshot."
        case let .serviceResponse(name): "Roon returned \(name)."
        }
    }
}
