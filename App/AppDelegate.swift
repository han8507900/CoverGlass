import UIKit

extension Notification.Name {
    // 快捷指令通过 carwithin:// 触发；ViewController 监听此通知执行动作。
    static let carWithinShortcut = Notification.Name("CarWithin.shortcut")
}

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: "Receiver", sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }

    // App 已在后台/前台时，系统通过此回调把 URL 送进来。
    func application(_ application: UIApplication, open url: URL,
                     options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        return Self.handle(url: url)
    }

    // 统一解析 URL 并广播动作。支持：
    //   carwithin://start   启动本机 CarPlay（已在运行则保持不变）
    //   carwithin://stop    停止本机 CarPlay
    //   carwithin://toggle  启动/停止切换
    static func handle(url: URL) -> Bool {
        guard url.scheme?.lowercased() == "carwithin" else { return false }
        let action = (url.host ?? "").lowercased()
        guard ["start", "stop", "toggle"].contains(action) else { return false }
        // 稍作延迟，确保 SceneDelegate 已建立 rootViewController 且 viewDidLoad 完成。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            NotificationCenter.default.post(name: .carWithinShortcut, object: action)
        }
        return true
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        let navigation = UINavigationController(rootViewController: ReceiverViewController())
        let appearance = UINavigationBarAppearance()
        appearance.configureWithDefaultBackground()
        appearance.titleTextAttributes = [.foregroundColor: UIColor.label]
        navigation.navigationBar.standardAppearance = appearance
        navigation.navigationBar.scrollEdgeAppearance = appearance
        navigation.navigationBar.tintColor = .systemBlue
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        self.window = window

        // 冷启动：App 未运行时由快捷指令打开 URL，系统把 URL 放在 connectionOptions 里。
        if let url = connectionOptions.urlContexts.first?.url {
            _ = AppDelegate.handle(url: url)
        }
    }

    // App 在后台时，从冷启动以外的场景收到 URL。
    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        guard let url = URLContexts.first?.url else { return }
        _ = AppDelegate.handle(url: url)
    }
}
