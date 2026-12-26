import Testing
@testable import LiveTranslate

struct InputDeviceTests {
    private let devices = [InputDevice(id: 1, uid: "built-in", name: "Built-in"), InputDevice(id: 2, uid: "usb", name: "USB")]

    @Test func usesTheChosenInputWhileConnected() {
        #expect(InputDevice.chosen("usb", from: devices)?.id == 2)
    }

    @Test(arguments: ["", "unplugged"])
    func otherwiseFollowsTheSystem(uid: String) { #expect(InputDevice.chosen(uid, from: devices) == nil) }
}
