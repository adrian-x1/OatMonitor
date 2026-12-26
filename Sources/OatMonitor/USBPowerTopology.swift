import Foundation
import IOKit

// Read individual properties only. Copying the entire AppleSmartBattery dictionary
// can synchronously fetch PowerOutDetails even when SMC has usable USB rails.
enum PowerRegistry {
    static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    static func collect<T>(_ iterator: io_iterator_t, _ read: (io_registry_entry_t) -> T?) -> [T] {
        defer { IOObjectRelease(iterator) }
        var values: [T] = []
        while true {
            let entry = IOIteratorNext(iterator)
            guard entry != 0 else { return values }
            defer { IOObjectRelease(entry) }
            if let value = read(entry) { values.append(value) }
        }
    }

    static func matching<T>(_ query: CFMutableDictionary?, _ read: (io_registry_entry_t) -> T?) -> [T] {
        var iterator: io_iterator_t = 0
        guard let query, IOServiceGetMatchingServices(kIOMainPortDefault, query, &iterator) == KERN_SUCCESS else { return [] }
        return collect(iterator, read)
    }

    static func ancestor<T>(_ entry: io_registry_entry_t, depth: Int, _ read: (io_registry_entry_t) -> T?) -> T? {
        var parent: io_registry_entry_t = 0
        guard depth > 0, IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(parent) }
        return read(parent) ?? ancestor(parent, depth: depth - 1, read)
    }
}

struct USBPowerTopology {
    private typealias Registry = PowerRegistry
    private typealias Device = (name: String, deviceClass: Int, location: Int)
    let interface: String?
    let inputChannel: Int?
    let names: [Int: String]

    static func outputs(_ watts: [Int: Double], inputChannel: Int?, names: [Int: String] = [:]) -> [USBOutput] {
        let active = watts.sorted { $0.key < $1.key }.compactMap { channel, power -> USBOutput? in
            guard channel > 0, (0.20...150).contains(power), channel != inputChannel else { return nil }
            return USBOutput(channel: channel, watts: power, name: names[channel])
        }
        return active.reduce(0) { $0 + $1.watts } <= 300 ? active : []
    }

    static func deviceName(_ devices: [(name: String, deviceClass: Int, location: Int)]) -> String? {
        let live = devices.filter { ![0x09, 0x11].contains($0.deviceClass) && !$0.name.isEmpty }
            .sorted { $0.location < $1.location }
        guard let first = live.first else { return nil }
        return live.count == 1 ? first.name : "\(first.name) +\(live.count - 1)"
    }

    private static func transportName(_ port: io_registry_entry_t) -> String? {
        var children: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(port, kIOServicePlane, &children) == KERN_SUCCESS else { return nil }
        let products = Registry.collect(children) { child -> String? in
            if IOObjectConformsTo(child, "IOPortTransportStateUSB2") != 0 {
                return Registry.property(child, "Product") as? String
            }
            if IOObjectConformsTo(child, "IOPortTransportStateDisplayPort") != 0 {
                return Registry.property(child, "ProductName") as? String
            }
            return nil
        }
        return products.first { !$0.isEmpty }
    }

    static func read() -> Self {
        let devices = Registry.matching(IOServiceMatching("IOUSBHostDevice")) { entry -> (String, Device)? in
            guard let name = Registry.property(entry, "USB Product Name") as? String,
                  let code = Registry.property(entry, "bDeviceClass") as? Int,
                  let location = Registry.property(entry, "locationID") as? Int,
                  let path = Registry.ancestor(entry, depth: 8, { Registry.property($0, "UsbIOPort") as? String }),
                  let port = path.split(separator: "/").last else { return nil }
            return (String(port), (name, code, location))
        }
        let ports = Registry.matching(IOServiceNameMatching("Port-USB-C")) { entry -> (Int, String, String?)? in
            guard Registry.property(entry, "PortTypeDescription") as? String == "USB-C",
                  let port = Registry.property(entry, "PortDescription") as? String,
                  let number = Registry.property(entry, "PortNumber") as? Int else { return nil }
            let name = deviceName(devices.filter { $0.0 == port }.map(\.1))
                ?? transportName(entry) ?? Registry.property(entry, "SOPMfgString") as? String
            return (number, port, name)
        }.sorted { $0.0 < $1.0 }

        let winner = Registry.matching(IOServiceMatching("IOPortFeaturePowerSource")) { entry -> (String, String?)? in
            guard Registry.property(entry, "WinningPowerSourceOption") != nil else { return nil }
            return Registry.ancestor(entry, depth: 3) { parent in
                guard let type = Registry.property(parent, "PortTypeDescription") as? String else { return nil }
                return (type, Registry.property(parent, "PortDescription") as? String)
            }
        }.first
        var names: [Int: String] = [:]
        var input: Int?
        for (index, port) in ports.enumerated() {
            names[index + 1] = port.2
            if winner?.1 == port.1 { input = index + 1 }
        }
        return Self(interface: winner?.0, inputChannel: input, names: names)
    }
}
