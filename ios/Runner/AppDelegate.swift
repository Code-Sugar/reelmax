import Flutter
import StoreKit
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    if let controller = window?.rootViewController as? FlutterViewController {
      let channel = FlutterMethodChannel(
        name: "reelmax/storefront", binaryMessenger: controller.binaryMessenger
      )
      channel.setMethodCallHandler { call, result in
        guard call.method == "displayPrices" else {
          result(FlutterMethodNotImplemented)
          return
        }
        guard #available(iOS 15.0, *), let ids = call.arguments as? [String] else {
          result([String: String]())
          return
        }
        Task { @MainActor in
          do {
            let products = try await Product.products(for: ids)
            result(Dictionary(uniqueKeysWithValues: products.map { ($0.id, $0.displayPrice) }))
          } catch {
            result(FlutterError(code: "storekit_prices", message: error.localizedDescription, details: nil))
          }
        }
      }
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
