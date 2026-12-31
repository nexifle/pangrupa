struct Failure: Codable, Error, Equatable {
    let code, message: String
    init(_ code: String, _ message: String) { self.code = code; self.message = message }
    static let missing = Failure("not_found", "Requested item not found.")
    static let invalid = Failure("invalid", "Invalid request.")
    static let forbidden = Failure("forbidden", "Local session required.")
    static let worker = Failure("cad", "The CAD worker could not complete this model.")
    static let storage = Failure("storage", "Could not read or write local project data.")
}
