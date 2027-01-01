import CoreBluetooth
import Testing
@testable import Hardware

struct BluetoothRadioStateTests {
    @Test(arguments: [
        (CBManagerState.poweredOn, BluetoothRadioState.poweredOn),
        (.poweredOff, .poweredOff),
        (.unknown, .unknown),
        (.resetting, .unknown),
        (.unsupported, .unknown),
        (.unauthorized, .unknown)
    ])
    func test_init_when_manager_reports_state_then_maps_it(managerState: CBManagerState, expected: BluetoothRadioState) {
        // When
        let state = BluetoothRadioState(managerState)

        // Then
        #expect(state == expected)
    }
}
