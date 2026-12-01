/// Where an AssemblyAI client reads the key, at each request: the stored key
/// (`{ APIKeyStore.current }`, every client's default) unless told otherwise.
public typealias APIKeyProvider = @Sendable () -> String?
