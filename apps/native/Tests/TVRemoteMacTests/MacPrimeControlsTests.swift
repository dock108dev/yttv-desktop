import Foundation
import Testing
@testable import TVRemoteMac

struct MacPrimeControlsTests {
    @Test func signedInRedirectMustRetainExactTitleAndProvider() {
        let saved = URL(string: "https://www.primevideo.com/detail/Title123")!
        let canonical = MacPrimeControls.title(saved)
        #expect(canonical != nil)
        #expect(MacPrimeControls.title(URL(string: "https://www.primevideo.com/region/na/detail/Title123?xdsso=1&ref_=atv_auth_red_aft")!) == canonical)
        #expect(MacPrimeControls.title(URL(string: "https://www.primevideo.com/detail/NewTitle")!) != canonical)
        #expect(MacPrimeControls.title(URL(string: "https://www.amazon.com/gp/video/detail/Title123")!) != canonical)
    }

    @Test func onlyOrdinaryTitleRoutesMatch() {
        for raw in [
            "https://www.primevideo.com/detail/Title123?autoplay=trailer",
            "https://www.primevideo.com/detail/Title123?xdsso=1&xdsso=1",
            "https://www.primevideo.com/detail/Title123?ref_=tracking#trailer",
            "https://www.primevideo.com/detail/%54itle123",
            "https://www.primevideo.com:444/detail/Title123",
            "https://signin@www.primevideo.com/detail/Title123",
            "https://www.primevideo.com.example/detail/Title123",
            "https://www.amazon.com/ap/signin",
        ] {
            #expect(MacPrimeControls.title(URL(string: raw)!) == nil, "\(raw)")
        }
    }

    @Test func navigationOriginDoesNotIncludeAuthenticationOrCheckout() throws {
        let saved = try #require(MacPrimeControls.title(URL(string: "https://www.amazon.com/gp/video/detail/B0EXAMPLE0")!))
        #expect(MacPrimeControls.isNavigationPage(URL(string: "https://www.amazon.com/gp/video/storefront")!, for: saved))
        #expect(!MacPrimeControls.isNavigationPage(URL(string: "https://www.amazon.com/ap/signin")!, for: saved))
        #expect(!MacPrimeControls.isNavigationPage(URL(string: "https://www.amazon.com/gp/cart/view.html")!, for: saved))
        #expect(!MacPrimeControls.isNavigationPage(URL(string: "https://www.primevideo.com/detail/B0EXAMPLE0")!, for: saved))
    }

    @Test func startLabelsCannotMatchTrailersOrFinancialActions() {
        for accepted in [" Play ", "Watch", "Watch Live", "Watch now", "Resume"] {
            #expect(MacPrimeControls.isTitlePlayLabel(accepted))
        }
        for rejected in ["Play trailer", "Watch trailer", "Watch with a free trial", "Rent", "Buy", "Subscribe", "Play/Pause"] {
            #expect(!MacPrimeControls.isTitlePlayLabel(rejected))
        }
    }

    @Test func focusMayUseTheExactPrimePlayerRegion() {
        #expect(MacPrimeControls.isPlayerLabel("Web Player"))
        #expect(!MacPrimeControls.isPlayerLabel("Web Player settings"))
        #expect(!MacPrimeControls.isPlayerLabel("Play trailer"))
        #expect(!MacPrimeControls.isPlayerLabel("Search Prime Video"))
    }
}
