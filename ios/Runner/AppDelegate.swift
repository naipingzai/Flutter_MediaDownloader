import AVFoundation
import Flutter
import UIKit

private final class DocumentExportDelegate: NSObject, UIDocumentPickerDelegate {
  private let completion: (Bool) -> Void

  init(completion: @escaping (Bool) -> Void) {
    self.completion = completion
  }

  func documentPicker(
    _ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]
  ) {
    completion(true)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    completion(false)
  }
}

@objc(AppFlutterViewController)
class AppFlutterViewController: FlutterViewController {
  static var blackoutActive = false

  override var prefersHomeIndicatorAutoHidden: Bool {
    AppFlutterViewController.blackoutActive
  }

  override var prefersStatusBarHidden: Bool {
    AppFlutterViewController.blackoutActive
  }

  override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation {
    .fade
  }
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var exportDelegate: DocumentExportDelegate?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MediaDownloaderVideoPoster") {
      let posterChannel = FlutterMethodChannel(
        name: "media_downloader/video_poster",
        binaryMessenger: registrar.messenger()
      )
      posterChannel.setMethodCallHandler { call, result in
        guard call.method == "firstFrame",
          let args = call.arguments as? [String: Any],
          let path = args["path"] as? String,
          FileManager.default.fileExists(atPath: path)
        else {
          result(nil)
          return
        }
        let timeMs = (args["timeMs"] as? NSNumber)?.doubleValue ?? 0
        DispatchQueue.global(qos: .userInitiated).async {
          let asset = AVURLAsset(url: URL(fileURLWithPath: path))
          let generator = AVAssetImageGenerator(asset: asset)
          generator.appliesPreferredTrackTransform = true
          generator.maximumSize = CGSize(width: 1280, height: 1280)
          generator.requestedTimeToleranceBefore = .zero
          generator.requestedTimeToleranceAfter = CMTime(seconds: 0.35, preferredTimescale: 600)
          let time = CMTime(seconds: timeMs / 1000.0, preferredTimescale: 600)
          var data: FlutterStandardTypedData?
          if let cg = try? generator.copyCGImage(at: time, actualTime: nil),
            let jpeg = UIImage(cgImage: cg).jpegData(compressionQuality: 0.88)
          {
            data = FlutterStandardTypedData(bytes: jpeg)
          }
          DispatchQueue.main.async {
            result(data)
          }
        }
      }
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MediaDownloaderForeground") {
      let foregroundChannel = FlutterMethodChannel(
        name: "media_downloader/foreground_keep_alive",
        binaryMessenger: registrar.messenger()
      )
      foregroundChannel.setMethodCallHandler { [weak self] call, result in
        let args = call.arguments as? [String: Any]
        let enabled = args?["enabled"] as? Bool ?? false
        switch call.method {
        case "setKeepScreenOn":
          DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = enabled
          }
          result(true)
        case "setBlackout":
          DispatchQueue.main.async {
            AppFlutterViewController.blackoutActive = enabled
            self?.updateSystemBarsForBlackout()
          }
          result(true)
        case "query":
          result([
            "supported": true,
            "enabled": UIApplication.shared.isIdleTimerDisabled,
          ])
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MediaDownloaderBackground") {
      let channel = FlutterMethodChannel(
        name: "media_downloader/background",
        binaryMessenger: registrar.messenger()
      )
      channel.setMethodCallHandler { [weak self] call, result in
        switch call.method {
        case "exportFiles":
          let args = call.arguments as? [String: Any]
          let paths = args?["paths"] as? [String] ?? []
          guard let self = self else {
            result(["ok": false, "error": "导出失败"])
            return
          }
          self.exportFiles(paths: paths, result: result)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }
  }

  private func exportFiles(paths: [String], result: @escaping FlutterResult) {
    let urls = paths
      .filter { FileManager.default.fileExists(atPath: $0) }
      .map { URL(fileURLWithPath: $0) }
    guard !urls.isEmpty else {
      result(["ok": false, "error": "没有可导出的媒体文件"])
      return
    }
    guard let root = topViewController() else {
      result(["ok": false, "error": "无法打开系统文件界面"])
      return
    }
    let picker: UIDocumentPickerViewController
    if #available(iOS 14.0, *) {
      picker = UIDocumentPickerViewController(forExporting: urls, asCopy: true)
    } else {
      picker = UIDocumentPickerViewController(urls: urls, in: .exportToService)
    }
    let delegate = DocumentExportDelegate { [weak self] ok in
      self?.exportDelegate = nil
      result(["ok": ok, "count": urls.count, "cancelled": !ok])
    }
    exportDelegate = delegate
    picker.delegate = delegate
    picker.modalPresentationStyle = .formSheet
    root.present(picker, animated: true)
  }

  private func updateSystemBarsForBlackout() {
    for scene in UIApplication.shared.connectedScenes {
      guard let windowScene = scene as? UIWindowScene else { continue }
      for window in windowScene.windows {
        window.rootViewController?.setNeedsUpdateOfHomeIndicatorAutoHidden()
        window.rootViewController?.setNeedsStatusBarAppearanceUpdate()
      }
    }
  }

  private func topViewController() -> UIViewController? {
    if let root = window?.rootViewController {
      var top = root
      while let presented = top.presentedViewController {
        top = presented
      }
      return top
    }
    for scene in UIApplication.shared.connectedScenes {
      guard let windowScene = scene as? UIWindowScene else { continue }
      if let root = windowScene.windows.first(where: { $0.isKeyWindow })?.rootViewController {
        var top = root
        while let presented = top.presentedViewController {
          top = presented
        }
        return top
      }
    }
    return nil
  }
}
