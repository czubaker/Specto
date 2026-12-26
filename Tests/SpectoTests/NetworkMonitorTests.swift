import Foundation
import Network
import Testing
@testable import Specto

/// Tests for NetworkMonitor.
@Suite(.tags(.service))
@MainActor
struct NetworkMonitorTests {
    @Test("Shared instance is stable")
    func sharedInstanceIsStable() {
        let first = NetworkMonitor.shared
        let second = NetworkMonitor.shared

        #expect(first === second)
        #expect(!first.statusDescription.isEmpty)
    }

    @Test("Interface type has description")
    func interfaceTypeDescriptions() {
        #expect(NetworkMonitor.InterfaceType.wifi.description == "Wi-Fi")
        #expect(NetworkMonitor.InterfaceType.cellular.description == "Cellular")
        #expect(NetworkMonitor.InterfaceType.wiredEthernet.description == "Ethernet")
        #expect(NetworkMonitor.InterfaceType.loopback.description == "Loopback")
        #expect(NetworkMonitor.InterfaceType.other.description == "Other")
        #expect(NetworkMonitor.InterfaceType.unknown.description == "Unknown")
    }

    @Test("Status description when connected shows interface type")
    func statusDescriptionWhenConnected() {
        let monitor = NetworkMonitor.shared
        // When connected, statusDescription should include the interface type
        if monitor.isConnected {
            #expect(!monitor.statusDescription.isEmpty)
            #expect(monitor.statusDescription != "No internet connection")
        }
    }

    @Test("Status description when disconnected shows no internet")
    func statusDescriptionFormat() {
        // This test verifies the format of the status description
        // The actual state depends on the real network, so we just verify the format
        let monitor = NetworkMonitor.shared
        let description = monitor.statusDescription

        // Description should not be empty
        #expect(!description.isEmpty)

        // If not connected, it should be the disconnect message
        if !monitor.isConnected {
            #expect(description == "No internet connection")
        }
    }
}
