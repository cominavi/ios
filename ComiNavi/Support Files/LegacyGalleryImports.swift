// The UIKit gallery in Views/Gallery (GalleryCollectionViewController and the
// files around it) calls SwifterSwift extensions such as `UIFont.bold` without
// importing SwifterSwift. That compiles only because Swift makes an extension
// visible to the whole module once any file imports its module, and this is
// the only file that does. Nothing presents that gallery. Delete it, this
// file, and the SwifterSwift package together.
import SwifterSwift
