import Foundation
@main struct RecoveryTests {
    static func main() {
        let results=IKAWABluetooth.offlineRecoveryChecks()
        for (label,passed) in results.sorted(by: {$0.key<$1.key}) {
            guard passed else {fatalError("FAIL: "+label)}
            print("PASS: "+label)
        }
        print("PASS: \(results.count) offline connection-recovery checks; no Bluetooth manager or hardware.")
    }
}
