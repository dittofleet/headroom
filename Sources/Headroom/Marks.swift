import AppKit
import HeadroomDesktop

extension DesktopService {
    /// Its mark, padded to sit like an SF Symbol in a toolbar.
    var image: NSImage? {
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="-4.5 -4.5 33 33" width="24" height="24" fill-rule="evenodd"><path d="\#(mark)"/></svg>"#
        let image = NSImage(data: Data(svg.utf8))
        image?.isTemplate = true
        return image
    }
}
