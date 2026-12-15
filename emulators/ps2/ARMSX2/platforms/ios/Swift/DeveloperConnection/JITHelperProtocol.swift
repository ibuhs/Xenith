// JITHelperProtocol.swift — the XPC interface between ARMSX2 and its JIT helper extension
// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Lintra (ubuntuiOS) by way of X360iOS.
//
// This file is compiled into both the app and DeveloperConnection/Helper.

import Foundation

@objc protocol ARMSX2JITService {
    /// Attaches StikJIT to the calling process. `script` is "universal" or "legacy",
    /// matching the JIT Script setting. Replies with nil once the debugger has detached.
    func enableJIT(pairingData: Data, script: String, reply: @escaping @Sendable (String?) -> Void)
}

@objc protocol ARMSX2JITClient {
    func updateJITStatus(_ status: String)
}
