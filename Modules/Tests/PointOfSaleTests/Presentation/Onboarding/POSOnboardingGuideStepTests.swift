import Testing
@testable import PointOfSale

struct POSOnboardingGuideStepTests {
    @Test func all_when_phone_then_first_step_mentions_Tap_to_Pay() {
        // When
        let steps = POSOnboardingGuideStep.all(isPhone: true)

        // Then
        #expect(steps[0].message.contains("Tap to Pay"))
    }

    @Test func all_when_tablet_then_first_step_does_not_mention_Tap_to_Pay() {
        // When
        let steps = POSOnboardingGuideStep.all(isPhone: false)

        // Then
        #expect(!steps[0].message.contains("Tap to Pay"))
    }

    @Test func all_then_phone_and_tablet_share_the_other_steps() {
        // When
        let phoneSteps = POSOnboardingGuideStep.all(isPhone: true)
        let tabletSteps = POSOnboardingGuideStep.all(isPhone: false)

        // Then
        #expect(phoneSteps.dropFirst() == tabletSteps.dropFirst())
    }

    @Test(arguments: [true, false])
    func all_then_only_the_first_step_has_the_video(isPhone: Bool) {
        // When
        let steps = POSOnboardingGuideStep.all(isPhone: isPhone)

        // Then
        #expect(steps.map(\.hasVideo) == [true, false, false])
    }
}
