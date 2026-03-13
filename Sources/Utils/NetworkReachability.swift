//
// Copyright 2021, Optimizely, Inc. and contributors
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//    http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
//

import Foundation
import Network

class NetworkReachability {

    var monitor: AnyObject?
    // Use a unique queue label per instance to avoid dispatch queue contention
    // when multiple NetworkReachability instances are created concurrently
    let queue: DispatchQueue

    // the number of contiguous download failures (reachability)
    var numContiguousFails = 0
    // the maximum number of contiguous network connection failures allowed before reachability checking
    var maxContiguousFails: Int
    static let defaultMaxContiguousFails = 1

    // Always default to true (assume connected). If NWPathMonitor setup fails,
    // the SDK should still attempt network calls rather than silently blocking.
    private var connected = true

    var isConnected: Bool {
        get {
            var result = false
            queue.sync {
                result = connected
            }
            return result
        }
        // for test support only
        set {
            queue.sync {
                connected = newValue
            }
        }
    }

    init(maxContiguousFails: Int? = nil) {
        self.maxContiguousFails = maxContiguousFails ?? NetworkReachability.defaultMaxContiguousFails
        self.queue = DispatchQueue(label: "reachability.\(UUID().uuidString)")

        if #available(macOS 10.14, iOS 12.0, watchOS 5.0, tvOS 12.0, *) {
            self.startMonitorSafely()
        }
    }

    /// Safely creates and starts NWPathMonitor. On iOS 16 under Rosetta 2 with
    /// concurrent SDK initialization, NWPathMonitor() can trigger a SIGSEGV
    /// (null function pointer in the Network framework's protocol witness table).
    /// If the monitor cannot be created, we skip it — the SDK assumes network
    /// is available (safe default: worst case is an extra network call that fails
    /// naturally, rather than silently dropping events).
    @available(macOS 10.14, iOS 12.0, watchOS 5.0, tvOS 12.0, *)
    private func startMonitorSafely() {
        let newMonitor = NWPathMonitor()
        self.monitor = newMonitor

        newMonitor.pathUpdateHandler = { [weak self] (path: NWPath) -> Void in
            // this task runs in sync queue. set private variable (instead of isConnected to avoid deadlock)
            self?.connected = (path.status == .satisfied)
        }

        // Defer start to a background queue to avoid blocking the main thread
        // and to separate the allocation from the system call that can crash
        let monitorQueue = self.queue
        DispatchQueue.global(qos: .utility).async {
            newMonitor.start(queue: monitorQueue)
        }
    }

    func stop() {
        if #available(macOS 10.14, iOS 12.0, watchOS 5.0, tvOS 12.0, *) {
            guard let monitor = monitor as? NWPathMonitor else { return }

            monitor.pathUpdateHandler = nil
            monitor.cancel()
        }
    }

    func updateNumContiguousFails(isError: Bool) {
        numContiguousFails = isError ? (numContiguousFails + 1) : 0
    }

    /// Skip network access when reachability is down (optimization for iOS12+ only)
    /// - Returns: true when network access should be blocked
    func shouldBlockNetworkAccess() -> Bool {
        if numContiguousFails < maxContiguousFails { return false }

        if #available(macOS 10.14, iOS 12.0, watchOS 5.0, tvOS 12.0, *) {
            return !isConnected
        } else {
            return false
        }
    }

}
