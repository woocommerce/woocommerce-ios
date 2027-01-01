#if DEBUG
import AppIntents
import Foundation

@available(iOS 27.3, *)
@AppIntent(.tool)
struct CompleteOrderIntent: AppIntent {
    static var title: LocalizedStringResource = "Mark order as completed"

    static var description = IntentDescription("Marks one WooCommerce order as completed after you confirm. The customer may be emailed about the change.")

    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @Parameter(title: "Order", description: "The order to mark as completed.")
    var order: OrderEntity

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<OrderEntity> & ProvidesDialog {
        let result = try await OrderIntentService().completeOrder(order) { text in
            try await requestConfirmation(dialog: IntentDialog(stringLiteral: text))
        }
        let message = result.wasAlreadyCompleted
            ? "Order #\(result.order.number) is already completed. Nothing was changed."
            : "Marked order #\(result.order.number) as completed."
        return .result(value: result.order, dialog: IntentDialog(stringLiteral: message))
    }
}
#endif
