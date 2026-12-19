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

/// Where the app's data comes from, above the open-source list (owner
/// feedback 2026-12-18, W8.5). The wording follows what each source asks
/// for (research R8 on cominavi/cominavi#109): Circle.ms's developer
/// guideline asks an app to name the Comike Web Catalog, link to it, say
/// that Comiket and Circle.ms are not responsible for the app, and say that
/// its API needs the paid plan; OpenStreetMap asks for its name and the
/// ODbL; the Comic Market Committee asks for nothing, and is credited as
/// good practice.
struct DataSourceNotice: Identifiable {
    let id: String
    let title: LocalizedStringResource
    let detail: LocalizedStringResource
    let url: URL

    static let all: [DataSourceNotice] = [
        DataSourceNotice(
            id: "circlems",
            title: LocalizedStringResource("Comike Web Catalog", table: "Profile"),
            detail: LocalizedStringResource(
                "Circles, their spaces and cuts, and your favorites, from the Comike Web Catalog of Circle.ms.",
                table: "Profile"
            ),
            url: URL(string: "https://webcatalog.circle.ms/")!
        ),
        DataSourceNotice(
            id: "comiket",
            title: LocalizedStringResource("Comic Market Committee", table: "Profile"),
            detail: LocalizedStringResource(
                "Entrances, waiting lines and routes on the map, in ComiNavi's own words, from the official catalog and website. Staff directions on the day take priority.",
                table: "Profile"
            ),
            url: URL(string: "https://www.comiket.co.jp/")!
        ),
        DataSourceNotice(
            id: "openstreetmap",
            title: LocalizedStringResource("OpenStreetMap", table: "Profile"),
            detail: LocalizedStringResource(
                "The base map: © OpenStreetMap contributors, available under the Open Database License. ComiNavi's changes to it are public in its source code.",
                table: "Profile"
            ),
            url: URL(string: "https://www.openstreetmap.org/copyright")!
        ),
    ]
}

struct LicensesScreen: View {
    var body: some View {
        List {
            Section {
                ForEach(DataSourceNotice.all) { source in
                    Link(destination: source.url) {
                        HStack(alignment: .firstTextBaseline, spacing: Spacing.small) {
                            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                                // Concrete colours: in a `Link` the
                                // hierarchical styles take the tint.
                                Text(source.title)
                                    .foregroundStyle(Color.primary)
                                Text(source.detail)
                                    .font(.footnote)
                                    .foregroundStyle(Color.secondary)
                                    .wrapsFully()
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "arrow.up.forward")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Color(uiColor: .tertiaryLabel))
                                .accessibilityHidden(true)
                        }
                    }
                    .accessibilityIdentifier("licenses-data-\(source.id)")
                }
            } header: {
                Text("Data", tableName: "Profile")
            } footer: {
                Text(
                    "Comiket and Circle.ms are not responsible for problems in ComiNavi. Features that use Circle.ms work only with a Comike Web Catalog account on the paid Gold plan.",
                    tableName: "Profile"
                )
            }
            Section {
                ForEach(LicenseNotice.bundled) { notice in
                    NavigationLink {
                        LicenseTextScreen(notice: notice)
                    } label: {
                        LabeledContent {
                            Text(verbatim: notice.license)
                        } label: {
                            // A package name is a Latin word. English
                            // typesetting hyphenates it ("Swifter- / Swift");
                            // a CJK language broke it as "SwifterSwif / t"
                            // (cominavi/cominavi#110 PA21).
                            Text(verbatim: notice.name)
                                .typesettingLanguage(Locale.Language(identifier: "en"))
                        }
                    }
                }
            } header: {
                Text("Open Source", tableName: "Profile")
            } footer: {
                Text("ComiNavi is built with these open-source projects.", tableName: "Profile")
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
