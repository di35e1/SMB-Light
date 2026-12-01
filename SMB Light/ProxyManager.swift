import Foundation
import SystemConfiguration
import os

class ProxyManager {
    
    /// Включает или выключает SOCKS прокси через вызов системной утилиты networksetup
    static func setSocksProxy(enabled: Bool, completion: @escaping (Bool) -> Void) {
        // Узнаем системное имя интерфейса (например, en0)
        guard let interfaceName = getPrimaryInterfaceName() else {
            Logger.system.error("Не удалось определить активный интерфейс")
            completion(false)
            return
        }
        
        // Узнаем человеческое имя интерфейса для networksetup (например, "Wi-Fi" или "Ethernet")
        getHardwareName(for: interfaceName) { hardwareName in
            guard let hardwareName = hardwareName else {
                Logger.system.error("Не удалось определить имя сети для \(interfaceName)")
                completion(false)
                return
            }
            
            let state = enabled ? "on" : "off"
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
            task.arguments = ["-setsocksfirewallproxystate", hardwareName, state]
            
            let pipe = Pipe()
            task.standardOutput = pipe
            task.standardError = pipe
            
            var outputData = Data()
            let outputLock = NSLock()
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if !chunk.isEmpty {
                    outputLock.lock()
                    outputData.append(chunk)
                    outputLock.unlock()
                }
            }
            
            task.terminationHandler = { process in
                pipe.fileHandleForReading.readabilityHandler = nil
                if process.terminationStatus == 0 {
                    completion(true)
                } else {
                    outputLock.lock()
                    let output = String(data: outputData, encoding: .utf8) ?? ""
                    outputLock.unlock()
                    Logger.system.error("Ошибка networksetup: \(output)")
                    completion(false)
                }
            }
            
            do {
                try task.run()
            } catch {
                pipe.fileHandleForReading.readabilityHandler = nil
                Logger.system.error("Ошибка запуска Process: \(error)")
                completion(false)
            }
        }
    }
    
    /// Вспомогательная функция: получает BSD имя (например, en0)
    private static func getPrimaryInterfaceName() -> String? {
        guard let store = SCDynamicStoreCreate(nil, "SmblightStatus" as CFString, nil, nil) else { return nil }
        let ipv4Key = SCDynamicStoreKeyCreateNetworkGlobalEntity(nil, kSCDynamicStoreDomainState, kSCEntNetIPv4)
        guard let ipv4Dict = SCDynamicStoreCopyValue(store, ipv4Key) as? [String: Any],
              let primaryInterface = ipv4Dict[kSCDynamicStorePropNetPrimaryInterface as String] as? String else {
            return nil
        }
        return primaryInterface
    }
    
    /// Вспомогательная функция: превращает "en0" в красивое имя (например, "Wi-Fi")
    private static func getHardwareName(for bsdName: String, completion: @escaping (String?) -> Void) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
        task.arguments = ["-listnetworkserviceorder"]
        
        let pipe = Pipe()
        task.standardOutput = pipe
        
        var outputData = Data()
        let outputLock = NSLock()
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if !chunk.isEmpty {
                outputLock.lock()
                outputData.append(chunk)
                outputLock.unlock()
            }
        }
        
        task.terminationHandler = { _ in
            pipe.fileHandleForReading.readabilityHandler = nil
            outputLock.lock()
            let output = String(data: outputData, encoding: .utf8) ?? ""
            outputLock.unlock()
            
            let lines = output.components(separatedBy: .newlines)
            for i in 0..<lines.count {
                if lines[i].contains("Device: \(bsdName)") {
                    // Предыдущая строка содержит нужное имя (например: "(1) Wi-Fi")
                    if i > 0 {
                        let nameLine = lines[i-1]
                        if let name = nameLine.components(separatedBy: ") ").last {
                            completion(name)
                            return
                        }
                    }
                }
            }
            completion(nil)
        }
        
        do {
            try task.run()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            completion(nil)
        }
    }

    /// Проверяет, включен ли сейчас SOCKS прокси на системном уровне (работает без паролей)
    static func isSocksProxyEnabled() -> Bool {
        // Создаем подключение к динамическому хранилищу состояния системы
        guard let store = SCDynamicStoreCreate(nil, "SmblightStatus" as CFString, nil, nil) else {
            return false
        }
        
        // Получаем специальный ключ для глобального состояния прокси в macOS
        let globalProxyKey = SCDynamicStoreKeyCreateNetworkGlobalEntity(nil, kSCDynamicStoreDomainState, kSCEntNetProxies)
        
        // Читаем словарь настроек
        if let proxyDict = SCDynamicStoreCopyValue(store, globalProxyKey) as? [String: Any] {
            // Извлекаем значение флага kSCPropNetProxiesSOCKSEnable (обычно это Int: 1 или 0)
            if let socksEnabled = proxyDict[kSCPropNetProxiesSOCKSEnable as String] as? Int {
                return socksEnabled == 1
            }
        }
        return false
    }
    
}
