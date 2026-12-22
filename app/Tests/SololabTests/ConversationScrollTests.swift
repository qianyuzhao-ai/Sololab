import SwiftUI
import Testing
@testable import Sololab

struct ConversationScrollTests {
    private func nearBottom(offset: CGFloat, contentHeight: CGFloat = 1885, inset: CGFloat = 106) -> Bool {
        ConversationView.nearBottom(ScrollGeometry(
            contentOffset: CGPoint(x: 0, y: offset),
            contentSize: CGSize(width: 880, height: contentHeight),
            contentInsets: EdgeInsets(top: 0, leading: 0, bottom: inset, trailing: 0),
            containerSize: CGSize(width: 880, height: 620)
        ))
    }

    @Test func composerOcclusionCountsAsUnreadDistance() {
        // At this offset the last 90 points sit behind the composer.
        #expect(!nearBottom(offset: 1281))
        #expect(nearBottom(offset: 1341))
        #expect(!nearBottom(offset: 1341, inset: 190))
    }

    @Test func bottomBounceAndShortConversationsStayNearBottom() {
        #expect(nearBottom(offset: 1371))
        #expect(nearBottom(offset: 1461))
        #expect(nearBottom(offset: -100, contentHeight: 500))
    }
}
