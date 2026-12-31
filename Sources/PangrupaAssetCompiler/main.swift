import Foundation

let args = CommandLine.arguments
let root = URL(fileURLWithPath: args[2]).resolvingSymlinksInPath()
var source = "import Foundation\nlet embeddedAssets: [String: Data] = {\n    var files = [String: Data]()\n"
for name in args.dropFirst(3) {
    let file = root.appendingPathComponent(name).resolvingSymlinksInPath()
    guard file.pathComponents.count > root.pathComponents.count,
          file.pathComponents.starts(with: root.pathComponents) else { throw CocoaError(.fileReadNoPermission) }
    let encoded = try Data(contentsOf: file).base64EncodedString()
    source += "    files[\(String(reflecting: name))] = Data(base64Encoded: \"\(encoded)\")!\n"
}
source += "    return files\n}()\n"
try source.write(toFile: args[1], atomically: true, encoding: .utf8)
