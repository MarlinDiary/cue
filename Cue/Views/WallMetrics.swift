import SwiftUI

/// Measurements taken from the Siri app on iOS 27. Margins and gaps stay fixed at every width;
/// the cards between them scale (see `CardMetrics`).
enum WallMetrics {
    static let margin: CGFloat = 15
    static let gap: CGFloat = 14.5
    /// iOS 27's own bottom search field (Messages): 48 pt tall, 27.5 pt in from both sides and from the bottom of
    /// the screen, so it is concentric with the display's corners.
    static let barHeight: CGFloat = 48
    static let barInset: CGFloat = 27.5
    /// With the keyboard up the system field widens to 8 pt from the screen's sides, lining up with the keys,
    /// and sits 8 pt above the keyboard (measured on the user's iPhone Air).
    static let barInsetOverKeyboard: CGFloat = 8
    /// The widest the wall's field runs over the keyboard, these gaps to the sides included, in the middle of a wide
    /// screen: Settings' search and its Close take 648 pt on iPhone Duo's inner one (measured 2026-12-25). As wide as the
    /// keyboard, the field ran right across the screen for a word.
    static let widestField: CGFloat = 648 + 2 * barInsetOverKeyboard
    /// While typing, Messages' search field shortens to make room for a 48 pt glass circle 12 pt to its right;
    /// together they keep the bar's full length.
    static let barSpacing: CGFloat = 12
    /// The home indicator's room at the bottom of the screen, which the keyboard covers.
    static let homeIndicator: CGFloat = 34
    /// How far in from the screen's side the middle of the column of bars runs, where the system lays its bars down
    /// the side (iPhone Duo): its buttons, its time and icons, measured at 418 pt across the cover screen's 466 and 903
    /// across the inner one's 951. Not the middle of the safe area's inset there, which is 6 pt further out.
    static let columnMiddle: CGFloat = 48
    /// How much of the screen's side the system keeps for that column, measured in the left half of iPhone Duo's Split
    /// View, where the window's safe area doesn't tell of it (`UIWindow.sides`): as much as it does elsewhere, where the
    /// status bar runs down the same side.
    static let column: CGFloat = 84
    /// How far content stays from the column's side of the screen, against its usual margin on the other: up to the
    /// safe area's edge there, 13 pt short of the column's buttons, as Settings' and Safari's content comes on iPhone
    /// Duo's cover screen (to 382 pt of its 466, their own margin of 20 kept on the other side). With its margins the
    /// same on both sides, the wall stood off the column by 28 pt and looked pushed over to the other side (user,
    /// 2026-10-31: "方向变化之后…卡片所在的位置…是不是都要进行一些改变呢？").
    static let towardColumn: CGFloat = 0
    /// The widest a column of text runs, with room beside it on a wide screen (iPhone Duo's inner screen), so its lines
    /// don't run on too long to read (user, 2026-10-31: "左右是不是要留白，以至于…一行的文字不会特别的长"): about the
    /// readable width iPadOS keeps.
    static let readableWidth: CGFloat = 640
    /// The width the words page needs for a word's page to stand beside the wall: iPhone Duo's inner screen on its side
    /// (951 pt, 867 of it beside the column), not held upright (669 pt).
    static let besideWidth: CGFloat = 800
    /// The wall beside a word's page, cards or list: Siri's own there, measured from the user's pictures of it (2026-12-25:
    /// 320 pt, 19⅓ in from both sides, so two cards of 133 pt), and Settings' sidebar as wide. At 390 pt it took two fifths
    /// of the screen (user: "展开状态下，是不是左边的这个卡片栏的话太太宽呢？"), and turned into a list it jumped to 320.
    static let besidePage: CGFloat = 320
    static let besideMargin: CGFloat = 58 / 3
    /// What the wall takes of a window that wide with something beside it: nothing in the system's picture of the app on
    /// iPhone Duo's cover, taken as the app goes to the background from the inner screen. What stands beside the wall has
    /// the cover to itself there: beside it, it was a strip a letter wide, and the app came up out of that picture as it
    /// was next opened on the cover (found 2026-12-25).
    static func wall(beside window: CGFloat) -> CGFloat { window < besideWidth ? 0 : besidePage }
    /// How far in from the wall the page beside it is set, as Siri's conversations are there.
    static let besideText: CGFloat = 30
    /// How much lower the right column of cards begins than the left, against a card's width, where Siri's own does
    /// (`CardGrid.stagger`): 46⅓ pt on iPhone Duo's inner screen, its cards 133⅓ wide, and 61⅔ on its cover, 173⅓.
    static let stagger: CGFloat = 0.352
    /// How far the wall's scroll view goes on under the foot of the screen there, a little more than the one column is
    /// lower than the other at the most (`CardGrid`).
    static let staggerRoom: CGFloat = 64
    /// The system's capsules of buttons down the side of iPhone Duo's cover, as measured there: 48 pt across, and the
    /// line round their glass half a point more on either side; 51 pt from one button to the next; and the foot of the
    /// lowest 24 pt over the screen's. A word's page's buttons in that column, which it draws itself, go by them
    /// (`WordPager.columnBar`).
    static let capsule: CGFloat = 48
    static let capsuleStep: CGFloat = 51
    static let capsuleFoot: CGFloat = 24
    /// The widest a wall's card grows before the wall takes another column: about the largest iPhone's (198 pt).
    static let widestCard: CGFloat = 220
    /// The tabs' capsule along the foot of iPhone Duo's inner screen held upright, as measured there (2026-12-16): 62 pt
    /// tall, its middle 52 pt above the screen's bottom edge. Add a Word stands beside it at the same height, as tall,
    /// as far in from the side as the wall's cards.
    static let footCircle: CGFloat = 62
    static let footCircleBottom: CGFloat = 52 - 62 / 2
    static let footCircleSide: CGFloat = margin

    /// How far in from the screen's sides a bottom bar sits, and how far above the bottom of the safe area, given
    /// that bottom (`keyboard`: 34 pt with the keyboard down, the keyboard's top while it is up, moving with it).
    /// Both change over the keyboard's last `barHeight` of travel, so a bar follows the keyboard exactly, into its
    /// resting place as the keyboard lands and out of it as the keyboard sets off (measured in the simulator: the
    /// safe area moves with the keyboard frame by frame, dragged keyboard and all).
    static func barPlacement(keyboard: CGFloat) -> (side: CGFloat, bottom: CGFloat) {
        // 0 at rest, 1 once the keyboard is more than a bar's height above the home indicator's 34 pt.
        let raised = min(max((keyboard - 34) / barHeight, 0), 1)
        return (barInset + (barInsetOverKeyboard - barInset) * raised,
                barInset - 34 + (barInsetOverKeyboard - barInset + 34) * raised)
    }
}

extension EnvironmentValues {
    /// The side of the screen the system lays its bars down, as on iPhone Duo's cover screen and on its inner screen held
    /// open on its side: the buttons of our own bars then go there too, as the system's toolbar buttons do, rather than
    /// float at the foot of the screen (user, 2026-10-31: "按照苹果的设计准则的话，是不是各种按钮的话它都应该放在右侧那
    /// 一列"). The trailing side, but the leading one in the left half of its Split View: margins and buttons set for the
    /// right-hand column there had the cards against the window's edge, a word's ↑ ↓ and Ask AI over its text, and Ask
    /// AI's field under the tabs (found 2026-12-27).
    @Entry var columnEdge: HorizontalEdge? = nil
    /// Whether it lays them down a side.
    var verticalBar: Bool { columnEdge != nil }
    /// Whether Add a Word stands over the tabs there: not yet, the column having come under a keyboard
    /// (`ReadsVerticalBar`).
    @Entry var addInColumn = false
    /// Whether a page is one of the app's tabs (iPhone Duo) rather than over the wall: no ✕ to close it then.
    @Entry var asTab = false
    /// Where the app has tabs: brings the field out over the wall, from Add a Word, which every tab shows over the tabs.
    @Entry var addWord: (() -> Void)? = nil
    /// Reviews a deck Ask AI handed over over the tabs, where it is one of them (`HomeView.dealt`).
    @Entry var openDeck: ((Chat.Deck) -> Void)? = nil
}

/// How the wall's cards are ordered, set in Settings (user, 2026-10-08: "这个排序的话…放在设置里面似乎更合理一些";
/// it was in the More menu, and went back to newest first at every launch).
enum WallOrder: String, CaseIterable, Identifiable {
    case newest, oldest, alphabetical
    static let storageKey = "wallOrder"
    var id: Self { self }
    var title: LocalizedStringKey {
        switch self {
        case .newest: "Newest First"
        case .oldest: "Oldest First"
        case .alphabetical: "A to Z"
        }
    }
}

/// A round button drawn by hand, its symbol in a glass circle the size of the system's bar buttons: the daily goal's − and
/// ＋ (`DailyGoalSheet`).
struct BarCircle: LabelStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.icon
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(isEnabled ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
            .frame(width: WallMetrics.barHeight, height: WallMetrics.barHeight)
            .contentShape(.circle)
            .glassEffect(.regular.interactive(), in: .circle)
    }
}
