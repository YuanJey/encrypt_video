import Flutter
import UIKit
import MobileCoreServices
import UniformTypeIdentifiers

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
        
        // Register our custom plugin using the provided engine registry
        if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ExternalStoragePlugin") {
            ExternalStoragePlugin.register(with: registrar)
        }
    }
}

public class ExternalStoragePlugin: NSObject, FlutterPlugin, UIDocumentPickerDelegate {
    
    private var activeSecurityBookmarks: [String: URL] = [:]
    private var pendingFlutterResult: FlutterResult?
    private var pendingFileName: String?
    
    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: "com.safetyknight/external_storage", binaryMessenger: registrar.messenger())
        let instance = ExternalStoragePlugin()
        registrar.addMethodCallDelegate(instance, channel: channel)
    }
    
    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        // Need to get the root view controller to present the picker
        guard let window = UIApplication.shared.windows.first(where: { $0.isKeyWindow }),
              let rootViewController = window.rootViewController else {
            result(FlutterError(code: "NO_VIEW_CONTROLLER", message: "Cannot find root view controller", details: nil))
            return
        }
        
        if call.method == "pickExternalFile" {
            self.pickExternalFile(result: result, from: rootViewController)
        } else if call.method == "pickExternalFolderAndCreate" {
            if let args = call.arguments as? [String: String],
               let fileName = args["fileName"] {
                self.pickExternalFolderAndCreate(fileName: fileName, result: result, from: rootViewController)
            } else {
                result(FlutterError(code: "INVALID_ARGUMENT", message: "FileName is required", details: nil))
            }
        } else if call.method == "releaseExternalFile" {
            if let args = call.arguments as? [String: String],
               let path = args["path"] {
                self.releaseExternalFile(path: path, result: result)
            } else {
                result(FlutterError(code: "INVALID_ARGUMENT", message: "Path is required", details: nil))
            }
        } else {
            result(FlutterMethodNotImplemented)
        }
    }
    
    private func pickExternalFile(result: @escaping FlutterResult, from controller: UIViewController) {
        self.pendingFlutterResult = result
        self.pendingFileName = nil
        
        let documentPicker: UIDocumentPickerViewController
        if #available(iOS 14.0, *) {
            documentPicker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: false)
        } else {
            documentPicker = UIDocumentPickerViewController(documentTypes: ["public.item"], in: .open)
        }
        
        documentPicker.delegate = self
        documentPicker.allowsMultipleSelection = false
        documentPicker.modalPresentationStyle = .formSheet
        
        controller.present(documentPicker, animated: true, completion: nil)
    }
    
    private func pickExternalFolderAndCreate(fileName: String, result: @escaping FlutterResult, from controller: UIViewController) {
        self.pendingFlutterResult = result
        self.pendingFileName = fileName
        
        let documentPicker: UIDocumentPickerViewController
        if #available(iOS 14.0, *) {
            documentPicker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        } else {
            documentPicker = UIDocumentPickerViewController(documentTypes: ["public.folder"], in: .open)
        }
        
        documentPicker.delegate = self
        documentPicker.allowsMultipleSelection = false
        documentPicker.modalPresentationStyle = .formSheet
        
        controller.present(documentPicker, animated: true, completion: nil)
    }
    
    private func releaseExternalFile(path: String, result: @escaping FlutterResult) {
        if let url = activeSecurityBookmarks[path] {
            url.stopAccessingSecurityScopedResource()
            activeSecurityBookmarks.removeValue(forKey: path)
            result(true)
        } else {
            result(false) // Not tracking this path
        }
    }
    
    // MARK: - UIDocumentPickerDelegate
    public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else {
            pendingFlutterResult?(nil)
            pendingFlutterResult = nil
            pendingFileName = nil
            return
        }
        
        let accessing = url.startAccessingSecurityScopedResource()
        
        if let fileName = pendingFileName {
            // FOLDER PICKER MODE
            let fileUrl = url.appendingPathComponent(fileName)
            
            FileManager.default.createFile(atPath: fileUrl.path, contents: nil, attributes: nil)
            
            if accessing {
                activeSecurityBookmarks[fileUrl.path] = url
            }
            
            pendingFlutterResult?(fileUrl.path)
            
        } else {
            // FILE PICKER MODE
            if accessing {
                activeSecurityBookmarks[url.path] = url
            }
            pendingFlutterResult?(url.path)
        }
        
        pendingFlutterResult = nil
        pendingFileName = nil
    }
    
    public func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        pendingFlutterResult?(nil)
        pendingFlutterResult = nil
        pendingFileName = nil
    }
}
