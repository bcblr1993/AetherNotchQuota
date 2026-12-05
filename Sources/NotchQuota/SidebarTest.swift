import AppKit

extension AppDelegate {
    func runSidebarTest() {
        Task { @MainActor in
            if CommandLine.arguments.contains("--companion-preview") { await CompanionPreview.run(); return }
            var failures = 0
            func check(_ value: Bool, _ label: String) {
                print("SIDEBAR \(label): \(value ? "PASS" : "FAIL")"); fflush(stdout); if !value { failures += 1 }
            }
            func wait(_ time: Double = 0.35) async { try? await Task.sleep(nanoseconds: UInt64(time * 1e9)) }
            @MainActor func waitForAtlas(_ spirit: SidebarAppearance) async {
                let resolved = spirit.resolvedLivingSpirit
                for _ in 0..<30 {
                    if LivingCompanionAtlas.cachedSpirit == resolved && LivingCompanionAtlas.cachedSpiritCount == 1 {
                        return
                    }
                    await wait(0.02)
                }
            }
            @MainActor func capture(_ name: String, view: NSView) {
                guard let path = ProcessInfo.processInfo.environment["NOTCHQUOTA_SMOKE_DIR"],
                      let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path).appendingPathComponent(name + ".png"))
            }

            setDisplayMode(.sidebar); await wait()
            guard let bar = sidebar else { check(false, "controller created"); exit(1) }

            // Dedicated 3-phase resting(0Hz) -> active burst(30Hz) -> resting(0Hz) resource benchmark
            if CommandLine.arguments.contains("--roam-benchmark"), let screen = NSScreen.main {
                bar.setAppearance(.kitsune)
                bar.setRoamMode(.stayPut)
                bar.place(at: NSPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.minY + 40), screen: screen, keepCollapsed: true)
                bar.triggerNapNow()
                await waitForAtlas(.kitsune)
                await wait(1.0)
                check(!bar.hasActiveFrameTimer && !bar.hasScheduledWakeTimer, "roam benchmark rest1 owns zero active or wake timers")
                check(LivingCompanionAtlas.cachedSpiritCount == 1 && bar.livingAtlasDecodedBytes <= 4 * 1024 * 1024, "roam benchmark loads single atlas <= 4 MiB")
                print("ROAM_BENCH rest1_start \(Date().timeIntervalSince1970)"); fflush(stdout)
                await wait(12.0)
                check(!bar.hasActiveFrameTimer, "roam benchmark rest1 maintains 0Hz frame timer")

                bar.setRoamMode(.edgeRoam)
                print("ROAM_BENCH active_start \(Date().timeIntervalSince1970)"); fflush(stdout)
                bar.throwToy(.orb)
                await wait(0.4)
                check(bar.hasActiveFrameTimer && bar.hasToyPanel, "roam benchmark orb throw activates 30Hz burst and toy panel")
                await wait(4.2)
                bar.triggerClimbAndPeek()
                await wait(3.5)
                bar.setAppearance(.astralKitty)
                await waitForAtlas(.astralKitty)
                check(LivingCompanionAtlas.cachedSpiritCount == 1 && bar.livingAtlasDecodedBytes <= 4 * 1024 * 1024,
                      "roam benchmark spirit switch retains capacity-1 atlas cache")
                bar.triggerQuotaMood(.full)
                await wait(3.8)
                bar.throwToy(.treat)
                await wait(3.0)

                bar.setRoamMode(.stayPut)
                bar.triggerNapNow()
                await wait(0.8)
                check(!bar.hasActiveFrameTimer && !bar.hasScheduledWakeTimer && !bar.hasToyPanel, "roam benchmark rest2 drops all timers and toys immediately")
                print("ROAM_BENCH rest2_start \(Date().timeIntervalSince1970)"); fflush(stdout)
                await wait(12.0)
                check(!bar.hasActiveFrameTimer, "roam benchmark rest2 stays at 0Hz frame timer")
                print("ROAM_BENCH complete \(Date().timeIntervalSince1970) decodedBytes=\(bar.livingAtlasDecodedBytes) cachedSpirits=\(LivingCompanionAtlas.cachedSpiritCount)"); fflush(stdout)

                bar.hide()
                check(!bar.hasActiveFrameTimer && !bar.hasScheduledWakeTimer && LivingCompanionAtlas.cachedSpiritCount == 0 && bar.livingAtlasDecodedBytes == 0,
                      "roam benchmark hide releases 100% of timers and atlas GPU memory")
                print("SIDEBAR COMPLETE: \(failures == 0 ? "PASS" : "FAIL")"); fflush(stdout)
                exit(failures == 0 ? 0 : 1)
            }

            if CommandLine.arguments.contains("--companion-benchmark"), let screen = NSScreen.main {
                bar.setAppearance(.kitsune)
                bar.setRoamMode(.edgeRoam)
                bar.place(at: NSPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.minY + 40), screen: screen, keepCollapsed: true)
                print("COMPANION BENCH ready \(Date().timeIntervalSince1970)"); fflush(stdout)
                bar.throwToy(.orb)
                await wait(0.5)
                check(bar.hasActiveFrameTimer && bar.hasToyPanel, "benchmark observes live orb chase burst")
                bar.setRoamMode(.stayPut)
                bar.triggerNapNow()
                await wait(1.0)
                check(!bar.hasActiveFrameTimer && !bar.hasScheduledWakeTimer && !bar.hasToyPanel, "benchmark resting spirit owns zero frame or wake timers")
                print("COMPANION BENCH idle \(Date().timeIntervalSince1970)"); fflush(stdout)
                await wait(6.0)
                bar.hide()
                check(LivingCompanionAtlas.cachedSpiritCount == 0 && bar.livingAtlasDecodedBytes == 0, "benchmark hide releases atlas cache")
                print("COMPANION BENCH COMPLETE: \(failures == 0 ? "PASS" : "FAIL")"); fflush(stdout)
                exit(failures == 0 ? 0 : 1)
            }

            // Existing quota-strip & detail contracts exercise quiet hover-expansion mode first.
            bar.toggleInteractiveCompanion()
            bar.toggleCompanionActivities()
            check(bar.panel.isVisible && !panel.isVisible && quotaStatusItem == nil, "third mode owns only sidebar")
            check(bar.cells.count == visibleTargets.count && rotationTimer == nil, "selected accounts stay fixed without rotation timer")
            let requests = lastAttempt
            let first = visibleTargets[0].id, second = visibleTargets[1].id
            bar.hover(first); bar.leave(first); await wait()
            check(!bar.detail.isVisible && bar.hoverWork == nil, "brief pointer pass does not open detail")
            bar.hover(first); await wait()
            check(bar.detail.isVisible && overviewModel.accounts.first?.id == first, "delayed hover opens correct detail")
            bar.leave(first); bar.cancelClose(); await wait(0.6)
            check(bar.detail.isVisible, "moving into detail cancels close")
            bar.select(second, pin: true); await wait()
            bar.leave(second); bar.hover(first); await wait(0.6)
            check(bar.pinned && bar.selectedID == second, "pinned detail survives exit and hover on other accounts")
            bar.togglePin(); await wait(0.7)
            check(!bar.detail.isVisible && bar.clock == nil, "unpin and leave closes and stops clock")
            for i in 0..<24 { bar.hover(visibleTargets[i % visibleTargets.count].id); await wait(0.035) }
            bar.hover(first); await wait(0.6)
            check(bar.selectedID == first && bar.hoverWork == nil, "rapid switching settles on final target")
            check(lastAttempt == requests, "hover and pin never query credentials or network")
            for candidate in visibleTargets {
                bar.select(candidate.id, pin: false); await wait(0.4)
                let expected = NSRect(x: bar.right ? 0 : 8, y: 0, width: OverviewLayout.width, height: bar.detailSurface.bounds.height)
                check(bar.detailHost?.frame == expected, "detail hosting frame matches window after changing quota count")
            }
            let savedAntigravity = states[.antigravity]
            states[.antigravity]?.error = "网络请求失败，请检查系统代理"
            bar.select(QuotaTarget.antigravity.id, pin: false); updateSidebar(); await wait(0.4)
            check(bar.detailHost?.frame.height == bar.detailSurface.bounds.height && bar.detailHost?.frame.minY == 0,
                  "error notice resizes detail without cropping header")
            capture("sidebar-error-detail", view: bar.detailSurface)
            for index in 0..<20 {
                bar.select(visibleTargets[index % visibleTargets.count].id, pin: false); await wait(0.025)
            }
            bar.select(first, pin: false); await wait(0.4)
            check(bar.detailHost?.frame.height == bar.detailSurface.bounds.height && bar.detailHost?.frame.minY == 0,
                  "rapid varying-height switches settle without clipping")
            check(bar.cells.allSatisfy { $0.toolTip == nil }, "account tooltips cannot cover quota details")
            bar.dismiss(animated: true); await wait(0.05); bar.select(first, pin: false); await wait(0.4)
            check(bar.detail.isVisible && bar.detail.alphaValue == 1 && bar.closeWork == nil && (bar.detailSurface.layer?.presentation()?.opacity ?? 1) > 0.99,
                  "reopening during fade does not inherit old hide animation")
            states[.antigravity] = savedAntigravity

            capture("sidebar-strip", view: bar.surface); capture("sidebar-detail", view: bar.detailSurface)
            bar.dismiss(animated: false); await wait()
            check(bar.clock == nil && bar.closeWork == nil && bar.hoverWork == nil, "idle owns no sidebar timers or scheduled work")
            suppressMotion = true; updateSidebar(); bar.select(first, pin: false)
            check(bar.cells.allSatisfy { $0.artwork.animationKeys()?.isEmpty != false } && bar.detailSurface.layer?.animationKeys()?.isEmpty != false, "reduced motion disables animations")
            suppressMotion = false
            hideTemporarily(for: 900); await wait()
            check(!bar.panel.isVisible && !bar.detail.isVisible && recoveryItem != nil, "temporary hide keeps independent recovery")
            restoreTemporaryVisibility(); await wait()
            check(bar.panel.isVisible && !bar.detail.isVisible, "restore shows sidebar without opening details")
            refreshSuspended = true; updateSidebar(); scheduleRotation()
            check(!bar.panel.isVisible && bar.clock == nil && rotationTimer == nil && !bar.hasActiveFrameTimer && LivingCompanionAtlas.cachedSpiritCount == 0,
                  "sleep stops sidebar work and clears GPU atlas")
            refreshSuspended = false; updateSidebar()
            check(bar.panel.isVisible, "wake restores sidebar")
            smokeInstalled = [.claude]; discoverInstalled(); updateSidebar()
            check(bar.cells.count == 1 && bar.panel.frame.height == 74, "one account shrinks strip")
            bar.select(visibleTargets[0].id, pin: true)
            smokeInstalled = []; discoverInstalled(); updateSidebar()
            check(!bar.panel.isVisible && !bar.detail.isVisible, "removing all accounts closes both windows")
            smokeInstalled = Provider.allCases; discoverInstalled(); updateSidebar()

            // Multi-screen binding checks (using expanded strip and collapsed spirit)
            for screen in NSScreen.screens {
                bar.place(at: NSPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY), screen: screen)
                bar.exitBar(); bar.setCollapsed(true)
                check(!bar.surface.chromeVisible && !bar.surface.hasChromeAnimation, "collapse removes dark chrome immediately")
                await wait(0.3)
                let petCenter = NSPoint(x: bar.panel.frame.midX, y: bar.panel.frame.midY)
                check(screen.visibleFrame.contains(petCenter), "collapsed living spirit stays on explicitly selected physical display")
                bar.setCollapsed(false); await wait(0.3)
                bar.screenChanged(); updateSidebar()
                check(screen.visibleFrame.contains(bar.panel.frame), "expand and display refresh retain physical display binding")
                bar.select(first, pin: false); await wait(0.3)
                check(screen.visibleFrame.contains(bar.detail.frame), "account details remain on sidebar display")
                bar.dismiss(animated: false)
            }

            // Context menu placement checks
            let contextMenu = makeMenu()
            for screen in NSScreen.screens {
                for right in [false, true] {
                    let source = SidebarLayout.frame(count: 8, screen: screen.visibleFrame, right: right, fraction: 0.5)
                    for clickY in [screen.visibleFrame.minY, screen.visibleFrame.midY, screen.visibleFrame.maxY] {
                        let anchor = SidebarLayout.menuAnchor(size: contextMenu.size, window: source,
                                                              screen: screen.visibleFrame, clickY: clickY)
                        let frame = NSRect(x: anchor.x, y: anchor.y - contextMenu.size.height,
                                           width: contextMenu.size.width, height: contextMenu.size.height)
                        check(screen.visibleFrame.contains(frame), "native context menu root fits source display at edge")
                    }
                }
                func checkSubmenus(_ menu: NSMenu) {
                    check(menu.size.width < screen.visibleFrame.width - 16 && menu.size.height < screen.visibleFrame.height - 16,
                          "native menu labels fit without scrolling")
                    for child in menu.items.compactMap(\.submenu) { checkSubmenus(child) }
                }
                checkSubmenus(contextMenu)
            }

            // Legacy non-character capsule & all v0.2.0 living spirits check
            if let screen = NSScreen.main {
                bar.setAppearance(.capsule)
                bar.place(at: NSPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY), screen: screen)
                check(!bar.docked && abs(bar.panel.frame.midX - screen.visibleFrame.midX) < 1, "legacy capsule drag placement supports free floating position")
                bar.exitBar(); bar.scheduleIdleCollapse(after: 0.1); await wait(0.5)
                check(bar.collapsed && bar.panel.frame.width == 60 && bar.clock == nil && bar.idleWork == nil, "idle floating capsule becomes quiet compact emblem")
                check(!bar.surface.chromeVisible && bar.surface.layer?.borderWidth == 0 && bar.surface.layer?.backgroundColor == nil,
                      "collapsed emblem has no capsule background or border")
                check(LivingCompanionAtlas.cachedSpiritCount == 0, "non-character style holds zero living spirit atlases")
                capture("sidebar-capsule", view: bar.surface)

                for style in SidebarAppearance.selectable {
                    bar.setAppearance(style)
                    await waitForAtlas(style)
                    check(bar.appearance == style && bar.collapsed, "living spirit switch preserves collapsed state: " + style.rawValue)
                    check(bar.panel.frame.size == DesktopBounds.defaultPetPanelSize, "living spirit uses fixed 128x128 panel: " + style.rawValue)
                    check(LivingCompanionAtlas.cachedSpiritCount == 1 && bar.livingAtlasDecodedBytes > 0 && bar.livingAtlasDecodedBytes <= 4 * 1024 * 1024,
                          "living spirit loads single GPU atlas <= 4 MiB: " + style.rawValue)
                    check(!bar.hasActiveFrameTimer, "resting living spirit owns zero 30Hz frame timers: " + style.rawValue)
                    capture("style-" + style.rawValue + "-floating", view: bar.surface)

                    for right in [false, true] {
                        bar.place(at: NSPoint(x: right ? screen.visibleFrame.maxX - 10 : screen.visibleFrame.minX + 10, y: screen.visibleFrame.midY), screen: screen)
                        bar.exitBar(); bar.setCollapsed(true); await wait(0.25)
                        capture("style-" + style.rawValue + (right ? "-right" : "-left"), view: bar.surface)
                        bar.enterBar()
                        check(!bar.collapsed && bar.expandWork == nil && !bar.hasActiveFrameTimer,
                              "quiet hover expands smart quota strip and pauses frame timer: " + style.rawValue)
                        await wait(0.3)
                        check(screen.visibleFrame.contains(bar.panel.frame), "expanded smart strip stays on display: " + style.rawValue)
                        capture("style-" + style.rawValue + (right ? "-right-expanded" : "-left-expanded"), view: bar.surface)
                        bar.exitBar(); await wait(0.2)
                    }

                    bar.exitBar(); bar.setCollapsed(true); await wait(0.25)
                    check(!bar.hasActiveFrameTimer, "collapsed living spirit rests at 0Hz: " + style.rawValue)
                    check(bar.cells.allSatisfy { $0.layer?.animationKeys()?.isEmpty != false && $0.artwork.animationKeys()?.isEmpty != false },
                          "fold stops invisible account animations: " + style.rawValue)

                    bar.showQuotaRecovery(accountID: first, windows: ["每周"], style: .edge)
                    check(bar.reminder.panel.isVisible && !bar.hasActiveFrameTimer, "living spirit supports quota recovery reminder: " + style.rawValue)
                    capture("style-" + style.rawValue + "-recovery", view: bar.reminder.view)
                    if let account = sidebarAccounts().first {
                        bar.reminder.showNext(accounts: [account], anchor: bar.panel.frame, screen: screen.visibleFrame, animated: false)
                        capture("style-" + style.rawValue + "-thought", view: bar.reminder.view)
                        check(!bar.reminder.view.hasMotion, "nonanimated themed reminder is still: " + style.rawValue)
                    }
                    bar.reminder.hide()
                    check(!bar.reminder.view.hasMotion, "hidden reminder cancels child animations: " + style.rawValue)

                    bar.hide()
                    check(!bar.hasActiveFrameTimer && !bar.hasScheduledWakeTimer && LivingCompanionAtlas.cachedSpiritCount == 0 && bar.livingAtlasDecodedBytes == 0,
                          "hidden spirit releases all timers and GPU textures: " + style.rawValue)
                    updateSidebar()
                    bar.place(at: NSPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.minY + 40), screen: screen, keepCollapsed: true)
                    await wait(0.25)
                }
                for i in 0..<10 {
                    bar.setAppearance(i.isMultiple(of: 2) ? .astralKitty : .kitsune)
                    check(LivingCompanionAtlas.cachedSpiritCount <= 1, "rapid 10x spirit switch preserves capacity <= 1")
                    await wait(0.08)
                }
                bar.setAppearance(.astralKitty)
                await waitForAtlas(.astralKitty)
                check(LivingCompanionAtlas.cachedSpiritCount == 1 && bar.livingAtlasDecodedBytes <= 4 * 1024 * 1024,
                      "rapid 10x spirit switch settles cleanly with single <= 4 MiB atlas")
                check(lastAttempt == requests, "appearance changes never request quota")

                // Thought reminder & recovery style checks on primary spirit
                bar.setAppearance(.kitsune)
                bar.place(at: NSPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.minY + 40), screen: screen, keepCollapsed: true)
                let savedRefresh = bar.onReminderRefresh
                var attempted: [String] = []
                let reminderAccounts = sidebarAccounts()
                bar.onReminderRefresh = { id in
                    attempted.append(id)
                    return attempted.count == 1 ? nil : reminderAccounts.first { $0.id == id }
                }
                bar.showThoughtReminder(); await wait(0.6)
                check(attempted.count == 2 && bar.reminder.panel.isVisible, "reminder skips unavailable account and shows next successful refresh")
                capture("thought-floating", view: bar.reminder.view)
                check(screen.visibleFrame.contains(bar.reminder.panel.frame), "thought cloud fits current display")
                await wait(5.2)
                check(!bar.reminder.panel.isVisible, "thought cloud disappears after five seconds")
                bar.reminder.showNext(accounts: reminderAccounts, anchor: bar.panel.frame, screen: screen.visibleFrame, animated: true)
                bar.reminder.view.leave?(); await wait(0.34)
                bar.reminder.view.enter?(); await wait(0.3)
                check(bar.reminder.panel.isVisible && bar.reminder.view.layer?.animation(forKey: "exit") == nil,
                      "pointer return cancels in-flight reminder dismissal")
                bar.reminder.hide()
                if let recoveryAccount = reminderAccounts.first {
                    for (style, name) in [(RecoveryStyle.cloud, "cloud"), (.bounce, "bounce"), (.edge, "edge")] {
                        bar.showQuotaRecovery(accountID: recoveryAccount.id, windows: ["5 小时"], style: style)
                        check(bar.reminder.panel.isVisible, "recovery \(name) is visible")
                        check(screen.visibleFrame.contains(bar.reminder.panel.frame), "recovery \(name) fits the display")
                        capture("recovery-\(name)", view: bar.reminder.view)
                    }
                    bar.reminder.hide()
                }
                bar.onReminderRefresh = { _ in nil }
                bar.showThoughtReminder(); await wait(0.3)
                check(!bar.reminder.panel.isVisible, "all offline accounts produce no stale reminder")
                bar.onReminderRefresh = savedRefresh
                bar.reminder.start()
                check(bar.reminder.timer?.timeInterval == 600, "thought reminder has one ten-minute timer")
                bar.hide()
                check(!bar.reminder.panel.isVisible && bar.reminder.timer == nil, "hide stops reminder and its timer")
                updateSidebar()
            }

            // Mode switching checks
            setDisplayMode(.menuBar); await wait()
            check(!bar.panel.isVisible && !bar.detail.isVisible && quotaStatusItem != nil && LivingCompanionAtlas.cachedSpiritCount == 0,
                  "switching to menu mode removes sidebar and releases atlas")
            setDisplayMode(.island); await wait()
            check(panel.isVisible && !bar.panel.isVisible && quotaStatusItem == nil, "switching to island restores original UI")

            // Living Spirit Interactive, Toy, Quota-Mood & Energy-Discipline Suite
            if let screen = NSScreen.main {
                setDisplayMode(.sidebar); await wait()
                bar.setAppearance(.kitsune)
                bar.setRoamMode(.edgeRoam)
                bar.place(at: NSPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.minY + 40), screen: screen, keepCollapsed: true)
                check(!bar.hasActiveFrameTimer && !bar.hasScheduledWakeTimer, "disabled daily activities hold zero wake timers")

                bar.toggleCompanionActivities()
                check(!bar.hasActiveFrameTimer && bar.hasScheduledWakeTimer, "enabled daily activities schedule one tolerant wake timer without spinning 30Hz")

                bar.toggleInteractiveCompanion()
                bar.enterBar()
                check(bar.collapsed && !bar.hasActiveFrameTimer, "playful hover glances without expanding strip or spinning 30Hz timer")

                // 4-poke escalation -> full-speed scamper flee
                bar.interactWithCompanion(clickCount: 1, at: 100.0)
                check(bar.collapsed && bar.hasActiveFrameTimer, "single tap pokes living spirit and starts 30Hz burst")
                bar.interactWithCompanion(clickCount: 1, at: 100.05) // debounced
                bar.interactWithCompanion(clickCount: 1, at: 100.4)
                bar.interactWithCompanion(clickCount: 1, at: 100.8)
                bar.interactWithCompanion(clickCount: 1, at: 101.2)
                if case .scamperFlee = bar.livingState { check(true, "4th poke triggers full-speed scamper flee") }
                else { check(false, "4th poke triggers full-speed scamper flee") }
                capture("living-kitsune-flee", view: bar.surface)

                // Double click opens quota strip in place and kills 30Hz timer
                bar.interactWithCompanion(clickCount: 2); await wait(0.4)
                check(!bar.collapsed && !bar.hasActiveFrameTimer && !bar.hasCompanionCaption && screen.visibleFrame.contains(bar.panel.frame),
                      "double click opens smart quota strip and stops 30Hz timer")
                bar.exitBar(); bar.setCollapsed(true); await wait(0.25)

                // Physical toy throw (.orb and .treat)
                bar.throwToy(.orb); await wait(0.25)
                check(bar.hasToyPanel && bar.hasActiveFrameTimer, "throwing starlight orb spawns ToyPanel and wakes 30Hz burst")
                capture("living-kitsune-orb", view: bar.surface)
                bar.throwToy(.treat); await wait(0.25)
                check(bar.hasToyPanel && bar.hasActiveFrameTimer, "throwing starry treat spawns ToyPanel")

                // Immediate nap -> 0 Hz rest & toy dismissed
                bar.triggerNapNow()
                check(bar.livingState == .curledSleep && !bar.hasActiveFrameTimer && !bar.hasToyPanel,
                      "nap immediately stops 30Hz timer and dismisses toy")

                // Quota mood strict isolation: unknown NEVER flops; real 0% flops and auto-drops to 0 Hz after micro-FX settles; 100% triggers zoomies
                bar.triggerQuotaMood(.unknown)
                check(bar.livingState == .restingSit, "unknown quota never triggers 0% flop")
                await wait(1.5)
                check(!bar.hasActiveFrameTimer, "unknown quota question-mark FX auto-drops back to 0Hz")
                bar.triggerQuotaMood(.zero)
                check(bar.livingState == .quotaFlopped && !bar.hasScheduledWakeTimer,
                      "real 0% quota triggers pancake flop with zero wake timer")
                await wait(1.6)
                check(bar.livingState == .quotaFlopped && !bar.hasActiveFrameTimer && !bar.hasScheduledWakeTimer,
                      "real 0% pancake flop settles permanently to 0Hz frame timer after micro-FX")
                capture("living-kitsune-zero", view: bar.surface)
                bar.triggerQuotaMood(.full)
                check(bar.hasActiveFrameTimer, "100% quota mood wakes zoomies burst")

                // Stay-put mode cancels roam & wake timer
                bar.setRoamMode(.stayPut)
                check(!bar.hasActiveFrameTimer && !bar.hasScheduledWakeTimer && bar.roamMode == .stayPut,
                      "stayPut mode stops active roam and cancels wake timer")

                // Reduced motion kills all timers while preserving quota access on double-click
                bar.setRoamMode(.edgeRoam)
                bar.throwToy(.orb)
                suppressMotion = true; updateSidebar()
                check(!bar.hasActiveFrameTimer && !bar.hasScheduledWakeTimer && !bar.hasToyPanel,
                      "reduced motion immediately kills 30Hz timer, wake timer, and toys")
                bar.interactWithCompanion(clickCount: 2)
                check(!bar.collapsed, "quota remains accessible with reduced motion")
                suppressMotion = false; updateSidebar()
                bar.exitBar(); bar.setCollapsed(true)

                // Hide releases everything and never triggers quota fetches
                bar.hide()
                check(!bar.hasActiveFrameTimer && !bar.hasScheduledWakeTimer && !bar.hasToyPanel && !bar.hasCompanionCaption && LivingCompanionAtlas.cachedSpiritCount == 0,
                      "hidden living spirit retains zero timers, toys, captions, or GPU atlases")
                check(lastAttempt == requests, "living spirit interactions never request account data")
            }

            if CommandLine.arguments.contains("--benchmark") {
                instances = (1...4).map { AntigravityInstance(appPath: "/Fixtures/Extra\($0).app", credentialPath: "/Fixtures/extra\($0).json", name: "Antigravity \($0)") }
                enabledInstances = Set(instances.map(\.id))
                for instance in instances {
                    let candidate = QuotaTarget(provider: .antigravity, instance: instance)
                    states[candidate] = states[.antigravity]
                    accountNames[candidate.id] = "account@example.com"
                }
                discoverInstalled(); setDisplayMode(.sidebar); await wait(1)
                print("BENCH idle_start \(Date().timeIntervalSince1970)"); fflush(stdout)
                await wait(20)
                print("BENCH switching_start \(Date().timeIntervalSince1970)"); fflush(stdout)
                var durations: [Double] = []
                for i in 0..<120 {
                    let started = ProcessInfo.processInfo.systemUptime
                    bar.select(visibleTargets[i % visibleTargets.count].id, pin: false)
                    durations.append((ProcessInfo.processInfo.systemUptime - started) * 1000)
                    await wait(0.18)
                }
                bar.dismiss(animated: false); bar.scheduleIdleCollapse(); await wait(1)
                print("BENCH idle_after_switching \(Date().timeIntervalSince1970)"); fflush(stdout)
                await wait(20)
                durations.sort()
                print("BENCH selection_main_thread_ms p50=\(durations[durations.count / 2]) p95=\(durations[Int(Double(durations.count) * 0.95)]) max=\(durations.last!)")
                check(bar.clock == nil && bar.hoverWork == nil && bar.closeWork == nil, "benchmark returns to no scheduled sidebar tasks")
            }

            print("SIDEBAR COMPLETE: \(failures == 0 ? "PASS" : "FAIL")"); fflush(stdout)
            exit(failures == 0 ? 0 : 1)
        }
    }
}
