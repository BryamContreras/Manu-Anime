import Flutter
import UIKit
import UnityAds

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ManuEpisodeAds") {
      EpisodeAds.register(with: registrar)
    }
  }
}

private final class EpisodeAds: NSObject, FlutterPlugin, UADSRewardedShowDelegate {
  private var pending: FlutterResult?
  private var requestID = UUID()
  private var timeout: DispatchWorkItem?
  private var showing: UADSRewardedAd?

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "app.manuanime/episode_rewarded_ads", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(EpisodeAds(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "cancel":
      finish("cancelled")
      result(nil)
    case "show":
      guard pending == nil, let args = call.arguments as? [String: Any],
        let game = args["gameId"] as? String, !game.isEmpty,
        let placement = args["placementId"] as? String, !placement.isEmpty
      else {
        result("unavailable")
        return
      }
      pending = result
      let id = UUID()
      requestID = id
      expire(after: 15, id: id)
      if UnityAds.isInitialized() {
        load(placement, id: id)
        return
      }
      UnityAds.setUserConsent(false)
      UnityAds.setUserOptOut(true)
      UnityAds.setNonBehavioral(true)
      let config = UADSInitializationConfigurationBuilder(gameId: game)
        .with(testMode: args["testMode"] as? Bool ?? true).build()
      UnityAds.initialize(config) { [weak self] error in
        DispatchQueue.main.async {
          guard let self, self.requestID == id else { return }
          if error == nil { self.load(placement, id: id) }
          else { self.finish("unavailable") }
        }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func load(_ placement: String, id: UUID) {
    let config = UADSLoadConfigurationBuilder(placementId: placement).build()
    UADSRewardedAd.load(config) { [weak self] ad, _ in
      DispatchQueue.main.async {
        guard let self, self.requestID == id else { return }
        guard let ad else { self.finish("unavailable"); return }
        guard let controller = UIApplication.shared.connectedScenes
          .compactMap({ $0 as? UIWindowScene })
          .first(where: { $0.activationState == .foregroundActive })?
          .windows.first(where: { $0.isKeyWindow })?.rootViewController,
          controller.presentedViewController == nil
        else {
          self.finish("cancelled")
          return
        }
        self.showing = ad
        self.expire(after: 180, id: id)
        ad.show(UADSShowConfigurationBuilder().with(viewController: controller).build(),
                delegate: self)
      }
    }
  }

  private func expire(after seconds: TimeInterval, id: UUID) {
    timeout?.cancel()
    let task = DispatchWorkItem { [weak self] in
      guard let self, self.requestID == id else { return }
      self.finish(self.showing == nil ? "unavailable" : "cancelled")
    }
    timeout = task
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: task)
  }

  private func finish(_ status: String) {
    timeout?.cancel()
    timeout = nil
    requestID = UUID()
    showing = nil
    let callback = pending
    pending = nil
    callback?(status)
  }

  func showDidStart(_ unityAd: UADSRewardedAd) {}
  func showDidClick(_ unityAd: UADSRewardedAd) {}
  func showDidReceiveReward(_ unityAd: UADSRewardedAd) {}

  func showDidFail(_ unityAd: UADSRewardedAd, error: UnityAdsError) {
    DispatchQueue.main.async { [weak self] in
      if self?.showing === unityAd { self?.finish("unavailable") }
    }
  }

  func showDidComplete(_ unityAd: UADSRewardedAd, with finishState: UADSShowFinishState) {
    DispatchQueue.main.async { [weak self] in
      if self?.showing === unityAd {
        self?.finish(finishState == .completed ? "earned" : "skipped")
      }
    }
  }
}
