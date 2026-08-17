import Darwin
import Foundation

/// Compteurs bruts du noyau, cumules depuis le demarrage. Une valeur seule ne
/// dit rien : c'est la difference entre deux relevés qui fait un pourcentage.
public struct CPUTicks: Sendable, Equatable {
    public let user: UInt64
    public let system: UInt64
    public let idle: UInt64
    public let nice: UInt64
    public init(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64) {
        self.user = user; self.system = system; self.idle = idle; self.nice = nice
    }
}

public struct SystemMetrics: Sendable {

    public init() {}

    // MARK: CPU

    public func cpuTicks() -> CPUTicks? {
        var size = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        var info = host_cpu_load_info()
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &size)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        return CPUTicks(user: UInt64(info.cpu_ticks.0),
                        system: UInt64(info.cpu_ticks.1),
                        idle: UInt64(info.cpu_ticks.2),
                        nice: UInt64(info.cpu_ticks.3))
    }

    /// Les deltas sont calcules en arithmetique signee et bornes a zero : un
    /// compteur qui recule (debordement, reinitialisation) donnerait sinon un
    /// pourcentage negatif, et un total nul donnerait NaN — qui contamine
    /// silencieusement tout le document jusqu'a l'encodage JSON.
    public static func cpuSample(from a: CPUTicks, to b: CPUTicks) -> CPUSample {
        func delta(_ x: UInt64, _ y: UInt64) -> Double {
            y >= x ? Double(y - x) : 0
        }
        let u = delta(a.user, b.user) + delta(a.nice, b.nice)
        let s = delta(a.system, b.system)
        let i = delta(a.idle, b.idle)
        let total = u + s + i
        guard total > 0 else {
            return CPUSample(busy: 0, user: 0, system: 0, idle: 0)
        }
        let up = u / total * 100, sp = s / total * 100, ip = i / total * 100
        return CPUSample(busy: 100 - ip, user: up, system: sp, idle: ip)
    }

    // MARK: Memoire

    public func memory() -> MemorySample? {
        var size = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        var vm = vm_statistics64()
        let kr = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &size)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }

        // La globale C `vm_kernel_page_size` est refusee par le controle strict
        // de concurrence de Swift 6 (etat mutable partage non-Sendable). On
        // recupere la meme valeur via l'appel Mach `host_page_size`, qui evite
        // la globale sans changer la valeur ni l'algorithme.
        var pageSize: vm_size_t = 0
        guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS else { return nil }
        let page = UInt64(pageSize)
        let mb = { (pages: UInt64) in Int(pages * page / 1_048_576) }
        let total = Int(ProcessInfo.processInfo.physicalMemory / 1_048_576)

        // "Utilise" suit la definition du Moniteur d'activite : ce qui n'est ni
        // libre ni immediatement recuperable.
        let used = mb(UInt64(vm.active_count) + UInt64(vm.wire_count)
                      + UInt64(vm.compressor_page_count))
        let percent = total > 0 ? min(100, used * 100 / total) : 0

        return MemorySample(usedMB: used,
                            totalMB: total,
                            wiredMB: mb(UInt64(vm.wire_count)),
                            compressedMB: mb(UInt64(vm.compressor_page_count)),
                            percent: percent)
    }

    // MARK: Charge

    public func load(ncpu: Int) -> LoadSample {
        var l = [Double](repeating: 0, count: 3)
        guard getloadavg(&l, 3) == 3 else {
            return LoadSample(m1: 0, m5: 0, m15: 0, percent: 0, trend: .stable)
        }
        let percent = ncpu > 0 ? Int(l[0] / Double(ncpu) * 100) : 0
        return LoadSample(m1: l[0], m5: l[1], m15: l[2],
                          percent: percent,
                          trend: Self.trend(m1: l[0], m15: l[2]))
    }

    /// Le seuil de 15% evite de qualifier de hausse le bruit normal d'une
    /// machine stable. C'est la pente qui informe, pas la valeur.
    public static func trend(m1: Double, m15: Double) -> LoadTrend {
        guard m15 > 0 else { return .stable }
        if m1 > m15 * 1.15 { return .enHausse }
        if m1 < m15 * 0.85 { return .enBaisse }
        return .stable
    }
}
