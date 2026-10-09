#if DEBUG
    import OCCore

    extension WorkflowSmoke {
        static func commandCases() -> [CaseRecord] {
            let blocked = CommandMetadata(
                action: .captureArea, title: OCAppStrings.captureArea,
                disabledReason: OCAppStrings.recordingNotRecording,
                globallyEligible: true, defaultBinding: nil, available: true)
            let disabled = CommandCenter(entries: [blocked])
            var rejectedRan = false
            disabled.on(.captureArea) { _ in rejectedRan = true }
            let refused = disabled.dispatch(CommandRequest(action: .captureArea, source: .menu))
            let available = CommandCenter.standard()
            var captures = 0
            var independent = 0
            var receivedSource: CommandSource?
            available.on(.captureArea) { request in
                captures += 1
                receivedSource = request.source
            }
            available.on(.openSettings) { _ in independent += 1 }
            available.on(.recordStop) { _ in independent += 1 }
            available.isBusy = true
            let busy = available.dispatch(CommandRequest(action: .captureArea, source: .hotkey))
            let settings = available.dispatch(CommandRequest(action: .openSettings, source: .menu))
            let stop = available.dispatch(CommandRequest(action: .recordStop, source: .menu))
            let unregistered = available.dispatch(CommandRequest(action: .captureWindow, source: .menu))
            available.isBusy = false
            let idle = available.dispatch(CommandRequest(action: .captureArea, source: .hotkey))
            return [
                CaseRecord(
                    name: "WF-01/09 disabled-command-policy",
                    passed: refused == .unavailable(reason: blocked.disabledReason) && !rejectedRan,
                    details: "A disabled command cannot run through a different dispatch surface"),
                CaseRecord(
                    name: "WF-01/02 live-command-busy-policy",
                    passed: busy == .busy && settings == .performed && stop == .performed
                        && unregistered == .busy && independent == 2 && idle == .performed && captures == 1
                        && receivedSource == .hotkey,
                    details:
                        "Busy blocks new captures while settings/recording transport stay usable; idle forwards one request"
                ),
            ]
        }
    }
#endif
