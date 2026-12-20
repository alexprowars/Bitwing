import Testing
import UserNotifications
@testable import Bitwing

@Test func notificationContentRespectsSoundAndPrivacy() {
    let full = CompletionAlerts.request(name: "Test download", server: "Demo", sound: true, names: true)
    #expect(full.content.body == "Test download")
    #expect(full.content.subtitle == "Demo")
    #expect(full.content.sound != nil)
    #expect(full.trigger == nil)
    let discreet = CompletionAlerts.request(name: "Test download", server: "Demo", sound: false, names: false)
    #expect(!discreet.content.body.contains("Test download"))
    #expect(discreet.content.subtitle.isEmpty)
    #expect(discreet.content.sound == nil)
    #expect(discreet.identifier != full.identifier)
}
