import Testing
import UIKit
@testable import Rivulet

@MainActor
struct SeasonMenuTests {
    private func makeView(_ labels: [String], selected: Int = 0) -> ExpandedDetailContainerView {
        let view = ExpandedDetailContainerView(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        view.setSeasons(labels, seasonRefIDs: labels.indices.map(String.init), selectedIndex: selected)
        return view
    }

    private func guides(in view: UIView) -> [UIFocusGuide] {
        view.layoutGuides.compactMap { $0 as? UIFocusGuide } + view.subviews.flatMap { guides(in: $0) }
    }

    @Test func episodesLeadUpToTheMenu() throws {
        let view = makeView(["Season 1", "Season 2", "Season 3"], selected: 1)
        let menu = try #require(view.seasonMenuFocusEnvironment as? MenuCapsuleButton)
        let guide = try #require(guides(in: view).first { $0.preferredFocusEnvironments.first === menu })

        #expect(menu.configuration?.title == "Season 2")
        #expect(guide.isEnabled)
        view.detailsFocusTarget = .seasons
        #expect(guide.isEnabled == false)

        view.selectSeason(2)
        #expect(menu.configuration?.title == "Season 3")
        #expect(menu.menu?.children.map { ($0 as? UIAction)?.state } == [.off, .off, .on])
        view.selectSeason(9)
        #expect(menu.configuration?.title == "Season 3")
    }

    @Test func oneSeasonHasNoMenu() {
        #expect(makeView(["Season 1"]).hasSeasonMenu == false)
        #expect(makeView([]).seasonMenuFocusEnvironment == nil)
    }
}
