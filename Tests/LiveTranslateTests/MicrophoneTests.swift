import Testing
@testable import LiveTranslate

struct MicrophoneTests {
    private let builtIn = InputDevice(id: 1, uid: "built-in", name: "Built-in")
    private let usb = InputDevice(id: 2, uid: "usb", name: "USB")

    @Test func namesTheInputInUse() {
        let chosen = Microphone.State(chosen: "USB", running: usb, wasChosen: true, systemDefault: builtIn)
        #expect(chosen.input == "USB")
        #expect(chosen.problem == nil)
    }

    @Test func followsTheSystemSilently() {
        let state = Microphone.State(chosen: nil, running: builtIn, wasChosen: false, systemDefault: builtIn)
        #expect(state.input == "Built-in")
        #expect(state.problem == nil)
    }

    @Test func saysWhenAnotherInputStandsIn() {
        let state = Microphone.State(chosen: "USB", running: builtIn, wasChosen: false, systemDefault: builtIn)
        #expect(state.input == "Built-in")
        #expect(state.problem == "USB isn’t available. Using Built-in instead.")
    }

    @Test func warnsWithoutAnyInput() {
        let system = Microphone.State(chosen: nil, running: nil, wasChosen: false, systemDefault: nil)
        #expect(system.input == nil)
        #expect(system.problem == "No microphone is connected. What you say isn’t included.")
        let chosen = Microphone.State(chosen: "USB", running: nil, wasChosen: false, systemDefault: nil)
        #expect(chosen.problem == "USB isn’t available. What you say isn’t included.")
        let broken = Microphone.State(chosen: nil, running: nil, wasChosen: false, systemDefault: builtIn)
        #expect(broken.problem == "Built-in isn’t available. What you say isn’t included.")
        let inPerson = Microphone.State(chosen: nil, running: nil, wasChosen: false, systemDefault: nil, isOnlySource: true)
        #expect(inPerson.problem == "No microphone is connected. Nothing is being transcribed.")
    }

    @Test func saysWhenAResumeUsesAnotherInput() {
        let before = InputBeforePause(input: "Headphones", chosen: "")
        let other = Microphone.State(chosen: nil, running: builtIn, wasChosen: false, systemDefault: builtIn)
        #expect(before.replacement(in: other, chosen: "") == "Built-in")
        // Chosen during the pause.
        #expect(before.replacement(in: other, chosen: "built-in") == nil)
        // The same as before.
        #expect(InputBeforePause(input: "Built-in", chosen: "").replacement(in: other, chosen: "") == nil)
        // There is a warning already.
        let standIn = Microphone.State(chosen: "USB", running: builtIn, wasChosen: false, systemDefault: builtIn)
        #expect(InputBeforePause(input: "USB", chosen: "usb").replacement(in: standIn, chosen: "usb") == nil)
    }
}
