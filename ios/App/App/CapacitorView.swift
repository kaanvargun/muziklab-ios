import SwiftUI
import Capacitor

public struct CapacitorView: UIViewControllerRepresentable {
    public func makeUIViewController(context: Context) -> CAPBridgeViewController {
        MlBridgeViewController() // uygulama içi eklentiler (MlCast) kayıtlı köprü (MlCastPlugin.swift)
    }

    public func updateUIViewController(_ vc: CAPBridgeViewController, context: Context) {}
}
