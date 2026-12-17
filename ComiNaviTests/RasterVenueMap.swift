import XCTest

@testable import ComiNavi

extension XCTestCase {
    /// Draws every catalog with the raster venue map until the test ends.
    /// The vector map is on by default (cominavi/cominavi#87); tests of the
    /// raster path (the map of a catalog without a bundled registration)
    /// call this in `setUp` so that the C104 and C108 test catalogs take it.
    func useRasterVenueMap() {
        useVenueMap(vector: false)
    }

    /// Draws every catalog with a bundled registration with the vector venue
    /// map until the test ends, whatever the simulator stored earlier.
    func useVectorVenueMap() {
        useVenueMap(vector: true)
    }

    private func useVenueMap(vector: Bool) {
        let defaults = UserDefaults.standard
        let key = VectorBaseMapSwitch.defaultsKey
        let saved: Bool? = defaults.object(forKey: key) == nil ? nil : defaults.bool(forKey: key)
        defaults.set(vector, forKey: key)
        addTeardownBlock {
            if let saved {
                UserDefaults.standard.set(saved, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }
}
