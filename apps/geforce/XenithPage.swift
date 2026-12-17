// GeForce NOW as a page of Xenith, made from the Xbox page (apps/xbox). The way back to the library is Xenith's own tab over the page
// (ios-app/app_page.mm).
import SwiftUI

@_cdecl("XenithAppPage")
public func xenithAppPage(_:  @escaping @convention(block) () -> Void) -> UnsafeMutableRawPointer {
    let page = UIHostingController(rootView: ContentView())
    page.view.backgroundColor = .black
    return Unmanaged.passRetained(page).toOpaque()
}
