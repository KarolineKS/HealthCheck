import Foundation
import UserNotifications

/// `HealthCheck --testar-aviso` (run from inside the .app): asks for notification permission, sends one alert and
/// prints what macOS answered. Used to find out why alerts don't show up.
enum NotificationProbe {
    static func run() -> Never {
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            let center = UNUserNotificationCenter.current()
            print("APP:", Bundle.main.bundleIdentifier ?? "sem identificador", "·", Bundle.main.bundlePath)
            do {
                let granted = try await center.requestAuthorization(options: [.alert, .sound])
                print("PERMISSÃO PEDIDA: concedida =", granted)
            } catch {
                print("PERMISSÃO PEDIDA: erro =", error.localizedDescription, (error as NSError).domain, (error as NSError).code)
            }
            let settings = await center.notificationSettings()
            print("AJUSTES: autorização =", settings.authorizationStatus.rawValue, "(0 não decidido, 1 negado, 2 permitido, 3 provisório)",
                  "· banner =", settings.alertSetting.rawValue, "· estilo =", settings.alertStyle.rawValue)
            let content = UNMutableNotificationContent()
            content.title = "Doc: teste de aviso"
            content.body = "Se tu está vendo isto, os alertas funcionam."
            do {
                try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
                print("ENVIO: aceito pelo macOS")
            } catch {
                print("ENVIO: erro =", error.localizedDescription)
            }
            done.signal()
        }
        done.wait()
        exit(0)
    }
}
