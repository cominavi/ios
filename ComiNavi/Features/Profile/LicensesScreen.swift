import SwiftUI

/// A notice from `Resources/Licenses.json`, which
/// `Scripts/generate-licenses.py` writes from the package checkouts.
struct LicenseNotice: Codable, Hashable, Identifiable {
    let name: String
    let url: URL
    let license: String
    let text: String

    var id: String { name }

    static let bundled: [LicenseNotice] = {
        guard let url = Bundle.main.url(forResource: "Licenses", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let notices = try? JSONDecoder().decode([LicenseNotice].self, from: data)
        else { return [] }
        return notices
    }()
}

struct LicensesScreen: View {
    var body: some View {
        List {
            Section {
                ForEach(LicenseNotice.bundled) { notice in
                    NavigationLink {
                        LicenseTextScreen(notice: notice)
                    } label: {
                        LabeledContent(notice.name, value: notice.license)
                    }
                }
            } footer: {
                Text("ComiNavi is built with these open-source projects and data.", tableName: "Profile")
            }
        }
        .listStyle(.insetGrouped)
        .readableFormWidth(ReadableWidth.form)
        .navigationTitle(Text("Licenses", tableName: "Profile"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LicenseTextScreen: View {
    let notice: LicenseNotice

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.medium) {
                Link(destination: notice.url) {
                    Text(notice.url.absoluteString)
                        .font(.footnote)
                }
                Text(notice.text)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding()
            .frame(maxWidth: ReadableWidth.form)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(Text(verbatim: notice.name))
        .navigationBarTitleDisplayMode(.inline)
    }
}
