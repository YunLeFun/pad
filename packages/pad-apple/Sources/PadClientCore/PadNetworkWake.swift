import dnssd
import Foundation
import PadProtocol

/// Ask Bonjour to wake a sleeping service while the control transport connects.
/// Keep the resolver alive for this attempt only. NWConnection handles resolution
/// independently so a network without a sleep proxy can still reconnect normally.
@MainActor
func requestNetworkWake(_ name: String) async throws {
    var resolver: DNSServiceRef?
    let status = DNSServiceResolve(
        &resolver, DNSServiceFlags(kDNSServiceFlagsWakeOnResolve), 0,
        name, PadServiceConstants.bonjourTCPType, "local.",
        { _, _, _, _, _, _, _, _, _, _ in }, nil
    )
    defer {
        if status == kDNSServiceErr_NoError, let resolver { DNSServiceRefDeallocate(resolver) }
    }
    guard status == kDNSServiceErr_NoError, let resolver,
          DNSServiceSetDispatchQueue(resolver, .main) == kDNSServiceErr_NoError else {
        throw URLError(.cannotFindHost)
    }
    try await Task.sleep(for: .seconds(8))
}
