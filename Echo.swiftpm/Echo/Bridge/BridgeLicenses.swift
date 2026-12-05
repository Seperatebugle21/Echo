import SwiftUI

/// A Bridge string in the app's language, with `%@` placeholders filled in order.
func bridgeText(_ key: String, _ arguments: CVarArg...) -> String {
    let format = EchoLocalization.string(key)
    return arguments.isEmpty ? format : String(format: format, arguments: arguments)
}

/// Bridge builds on two MIT-licensed projects. The MIT License asks that this
/// notice stays with the software.
enum BridgeLicenses {
    struct Notice: Identifiable {
        var id: String { name }
        let name: String
        let url: URL
        let copyright: String
    }

    static let notices = [
        Notice(name: "ByeTunes", url: URL(string: "https://github.com/EduAlexxis/ByeTunes")!,
               copyright: "Copyright (c) 2026 Edualexxis"),
        Notice(name: "idevice", url: URL(string: "https://github.com/jkcoxson/idevice")!,
               copyright: "Copyright 2026 Jackson Coxson")
    ]

    static let mitText = """
    Permission is hereby granted, free of charge, to any person obtaining a copy \
    of this software and associated documentation files (the "Software"), to deal \
    in the Software without restriction, including without limitation the rights \
    to use, copy, modify, merge, publish, distribute, sublicense, and/or sell \
    copies of the Software, and to permit persons to whom the Software is \
    furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in all \
    copies or substantial portions of the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR \
    IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, \
    FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE \
    AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER \
    LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, \
    OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE \
    SOFTWARE.
    """
}

/// Settings → About → Licenses.
struct BridgeLicensesView: View {
    var body: some View {
        Form {
            Section {
                Text("bridge_licenses_intro").foregroundStyle(.secondary)
            }
            ForEach(BridgeLicenses.notices) { notice in
                Section {
                    Link(destination: notice.url) {
                        Label(notice.url.absoluteString, systemImage: "arrow.up.right.square")
                    }
                    Text(verbatim: "MIT License\n\n\(notice.copyright)\n\n\(BridgeLicenses.mitText)")
                        .font(.footnote.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                } header: {
                    Text(verbatim: notice.name)
                }
            }
        }
        .navigationTitle("bridge_licenses_title")
        .navigationBarTitleDisplayMode(.inline)
    }
}
