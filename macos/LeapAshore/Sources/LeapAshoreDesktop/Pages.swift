import SwiftUI

extension Studio {
    @ViewBuilder var page: some View {
        switch m.route {
        case .unsubscribe(let link): UnsubscribeScreen(m: m, link: link)
        case .overview: OverviewScreen(m: m)
        case .privacy: PrivacyScreen(m: m)
        case .roadmap: RoadmapScreen(m: m)
        case .materials:
            let record = m.item(m.picked)
            if m.signedIn && m.focusedMaterials && record.present {
                ProjectInspector(m: m, record: record, inMaterials: true).id(record.id)
            } else {
                MaterialsScreen(m: m)
            }
        case .applications: ApplicationsScreen(m: m)
        case .advisor: AdvisorScreen(m: m)
        case .schools: SchoolsScreen(m: m)
        case .profile: ProfileScreen(m: m)
        case .portfolio: PortfolioScreen(m: m)
        case .tiers: TiersScreen(m: m)
        case .school(let slug): SchoolScreen(m: m, slug: slug)
        case .program(let id): ProgramScreen(m: m, id: id)
        case .admin: AdminScreen(m: m)
        case .source(let id): SourceReview(m: m, id: id)
        }
    }
    @ViewBuilder var dockView: some View { AdvisorScreen(m: m, dock: true) }
    @ViewBuilder func panel(_ modal: Modal) -> some View {
        switch modal {
        case .login: LoginScreen(m: m)
        case .review: ReviewPicker(m: m)
        case .settings(let name): SettingsSheet(m: m, tab: name)
        case .search: SearchPanel(m: m)
        case .profile: ProfileEditor(m: m)
        case .editor(let id): ApplicationEditor(m: m, id: id)
        case .statusChange(let id, let next): StatusConflict(m: m, id: id, next: next)
        case .removal(let id): RemoveApplication(m: m, id: id)
        case .document(let id): DocumentDetails(m: m, id: id)
        case .file(let task, let version): FileUpload(m: m, task: task, version: version)
        case .adminGap(let id): GapPanel(m: m, id: id)
        }
    }
}
