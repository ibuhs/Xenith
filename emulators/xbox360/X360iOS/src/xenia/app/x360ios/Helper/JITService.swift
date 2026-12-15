// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

@objc protocol X360iOSJITService {
    func enableJIT(pairingData: Data, reply: @escaping (String?) -> Void)
}

@objc protocol X360iOSJITClient {
    func updateJITStatus(_ status: String)
}
