enum EditorMessage {
    struct AddOrder: BridgePayload {
        static let messageType = "addOrder"
        let sku: String
    }
}

func register() {
    messages.on(EditorMessage.AddOrder.self) { order in
        accept(order)
    }
}
