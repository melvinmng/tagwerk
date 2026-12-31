/// Calendar marker outside the task namespace. Never auto-link study time by its generic title.
public enum StudyBlockLink {
    public static let prefix = "tagwerk://study/"

    public static func matches(_ key: String) -> Bool {
        key.hasPrefix(prefix) && key.utf8.count == prefix.utf8.count + 64
            && key.dropFirst(prefix.count).allSatisfy(\.isHexDigit)
    }
}
