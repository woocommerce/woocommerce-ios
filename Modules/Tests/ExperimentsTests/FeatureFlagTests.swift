import Experiments
import Testing

struct FeatureFlagTests {
    @Test func test_rawValue_when_flag_is_added_then_is_written_out_so_the_server_key_is_never_forgotten() {
        // Without `= "key"` Swift uses the case name, which the server never sends.
        let flagsWithoutKey = FeatureFlag.allCases.filter { $0.rawValue == String(describing: $0) }

        #expect(flagsWithoutKey.isEmpty)
    }
}
