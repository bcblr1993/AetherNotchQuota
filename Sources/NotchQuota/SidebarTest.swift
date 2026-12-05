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
            let pet = ensureCompanion()

            // Dedicated 3-phase resting(0Hz) -> active burst(30Hz) -> resting(0Hz) resource benchmark on decoupled LivingCompanionHost
            if CommandLine.arguments.contains("--roam-benchmark"), let screen = NSScreen.main {
                pet.setEnabled(true)
                pet.setAppearance(.kitsune)
                pet.setRoamMode(.stayPut)
                pet.place(at: NSPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.minY + 40), screen: screen)
                pet.triggerNapNow()
                await waitForAtlas(.kitsune)
                await wait(1.0)
                check(!pet.hasActiveFrameTimer && !pet.hasScheduledWakeTimer, "roam benchmark rest1 owns zero active or wake timers")
                check(LivingCompanionAtlas.cachedSpiritCount == 1 && pet.livingAtlasDecodedBytes <= 4 * 1024 * 1024, "roam benchmark loads single atlas <= 4 MiB")
                print("ROAM_BENCH rest1_start \(Date().timeIntervalSince1970)"); fflush(stdout)
                await wait(12.0)
                check(!pet.hasActiveFrameTimer, "roam benchmark rest1 maintains 0Hz frame timer")

                pet.setRoamMode(.edgeRoam)
                print("ROAM_BENCH active_start \(Date().timeIntervalSince1970)"); fflush(stdout)
                pet.throwToy(.orb)
                await wait(0.4)
                check(pet.hasActiveFrameTimer && pet.hasToyPanel, "roam benchmark orb throw activates 30Hz burst and toy panel")
                await wait(4.2)
                pet.triggerClimbAndPeek()
                await wait(3.5)
                pet.setAppearance(.astralKitty)
                await waitForAtlas(.astralKitty)
                check(LivingCompanionAtlas.cachedSpiritCount == 1 && pet.livingAtlasDecodedBytes <= 4 * 1024 * 1024,
                      "roam benchmark spirit switch retains capacity-1 atlas cache")
                pet.triggerQuotaMood(.full)
                await wait(3.8)
                pet.throwToy(.treat)
                await wait(3.0)

                pet.setRoamMode(.stayPut)
                pet.triggerNapNow()
                await wait(0.8)
                check(!pet.hasActiveFrameTimer && !pet.hasScheduledWakeTimer && !pet.hasToyPanel, "roam benchmark rest2 drops all timers and toys immediately")
                print("ROAM_BENCH rest2_start \(Date().timeIntervalSince1970)"); fflush(stdout)
                await wait(12.0)
                check(!pet.hasActiveFrameTimer, "roam benchmark rest2 stays at 0Hz frame timer")
                print("ROAM_BENCH complete \(Date().timeIntervalSince1970) decodedBytes=\(pet.livingAtlasDecodedBytes) cachedSpirits=\(LivingCompanionAtlas.cachedSpiritCount)"); fflush(stdout)

                pet.hide()
                check(!pet.hasActiveFrameTimer && !pet.hasScheduledWakeTimer && LivingCompanionAtlas.cachedSpiritCount == 0 && pet.livingAtlasDecodedBytes == 0,
                      "roam benchmark hide releases 100% of timers and atlas GPU memory")
                print("SIDEBAR COMPLETE: \(failures == 0 ? "PASS" : "FAIL")"); fflush(stdout)
                exit(failures == 0 ? 0 : 1)
            }

            if CommandLine.arguments.contains("--companion-benchmark"), let screen = NSScreen.main {
                pet.setEnabled(true)
                pet.setAppearance(.kitsune)
                pet.setRoamMode(.edgeRoam)
                pet.place(at: NSPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.minY + 40), screen: screen)
                print("COMPANION BENCH ready \(Date().timeIntervalSince1970)"); fflush(stdout)
                pet.throwToy(.orb)
                await wait(0.5)
                check(pet.hasActiveFrameTimer && pet.hasToyPanel, "benchmark observes live orb chase burst")
                pet.setRoamMode(.stayPut)
                pet.triggerNapNow()
                await wait(1.0)
                check(!pet.hasActiveFrameTimer && !pet.hasScheduledWakeTimer && !pet.hasToyPanel, "benchmark resting spirit owns zero frame or wake timers")
                print("COMPANION BENCH idle \(Date().timeIntervalSince1970)"); fflush(stdout)
                await wait(6.0)
                pet.hide()
                check(LivingCompanionAtlas.cachedSpiritCount == 0 && pet.livingAtlasDecodedBytes == 0, "benchmark hide releases atlas cache")
                print("COMPANION BENCH COMPLETE: \(failures == 0 ? "PASS" : "FAIL")"); fflush(stdout)
                exit(failures == 0 ? 0 : 1)
            }

            // 1. Focused Sidebar Strip & Sleek 10pt Edge-Handle Checks (Decoupled from pet!)
            pet.setEnabled(false)
            check(bar.panel.isVisible && !panel.isVisible && quotaStatusItem == nil && !pet.panel.isVisible, "sidebar mode owns only sidebar when pet is disabled")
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

            // Temporary hide & sleep release both sidebar and companion cleanly
            pet.setEnabled(true); updateCompanion()
            hideTemporarily(for: 900); await wait()
            check(!bar.panel.isVisible && !bar.detail.isVisible && !pet.panel.isVisible && recoveryItem != nil, "temporary hide hides both sidebar and companion")
            restoreTemporaryVisibility(); await wait()
            check(bar.panel.isVisible && !bar.detail.isVisible && pet.panel.isVisible, "restore shows sidebar and companion without opening details")
            refreshSuspended = true; updateSidebar(); updateCompanion(); scheduleRotation()
            check(!bar.panel.isVisible && bar.clock == nil && rotationTimer == nil && !pet.hasActiveFrameTimer && LivingCompanionAtlas.cachedSpiritCount == 0,
                  "sleep stops sidebar/companion work and clears GPU atlas")
            refreshSuspended = false; updateSidebar(); updateCompanion()
            check(bar.panel.isVisible && pet.panel.isVisible, "wake restores sidebar and companion")
            pet.setEnabled(false)

            smokeInstalled = [.claude]; discoverInstalled(); updateSidebar()
            check(bar.cells.count == 1 && bar.panel.frame.height == 74, "one account shrinks strip")
            bar.select(visibleTargets[0].id, pin: true)
            smokeInstalled = []; discoverInstalled(); updateSidebar()
            check(!bar.panel.isVisible && !bar.detail.isVisible, "removing all accounts closes both windows")
            smokeInstalled = Provider.allCases; discoverInstalled(); updateSidebar()

            // Multi-screen binding & sleek 10pt edge-handle hover-expansion checks
            for screen in NSScreen.screens {
                bar.place(at: NSPoint(x: screen.visibleFrame.maxX - 10, y: screen.visibleFrame.midY), screen: screen)
                bar.exitBar(); bar.setCollapsed(true); await wait(0.3)
                check(bar.collapsed && bar.docked && bar.panel.frame.width == SidebarLayout.edgeHandleWidth,
                      "idle docked sidebar collapses into 10pt color-coded edge handle")
                check(screen.visibleFrame.contains(bar.panel.frame), "edge handle remains strictly inside physical display")
                capture("sidebar-edge-handle", view: bar.surface)
                bar.enterBar(); await wait(0.3)
                check(!bar.collapsed && bar.panel.frame.width == SidebarLayout.width && screen.visibleFrame.contains(bar.panel.frame),
                      "hovering 10pt edge handle expands full vertical strip smoothly")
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

            // 2. Decoupled LivingCompanionHost Checks Across All 3 Display Modes
            if let screen = NSScreen.main {
                pet.setEnabled(true)
                pet.place(at: NSPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.minY + 40), screen: screen)
                updateCompanion(); await wait(0.25)

                for style in SidebarAppearance.selectable {
                    setCompanionAppearance(style)
                    await waitForAtlas(style)
                    check(pet.appearance == style && pet.panel.isVisible, "decoupled living spirit switch keeps companion active: " + style.rawValue)
                    check(pet.panel.frame.size == DesktopBounds.defaultPetPanelSize, "living spirit uses fixed 128x128 panel: " + style.rawValue)
                    check(LivingCompanionAtlas.cachedSpiritCount == 1 && pet.livingAtlasDecodedBytes > 0 && pet.livingAtlasDecodedBytes <= 4 * 1024 * 1024,
                          "living spirit loads single GPU atlas <= 4 MiB: " + style.rawValue)
                    check(!pet.hasActiveFrameTimer, "resting living spirit owns zero 30Hz frame timers: " + style.rawValue)
                    capture("style-" + style.rawValue + "-floating", view: pet.surface)

                    pet.showQuotaRecovery(accountID: first, windows: ["每周"], style: .edge)
                    check(pet.reminder.panel.isVisible && !pet.hasActiveFrameTimer, "living spirit supports quota recovery reminder: " + style.rawValue)
                    capture("style-" + style.rawValue + "-recovery", view: pet.reminder.view)
                    if let account = sidebarAccounts().first {
                        pet.reminder.showNext(accounts: [account], anchor: pet.panel.frame, screen: screen.visibleFrame, animated: false)
                        capture("style-" + style.rawValue + "-thought", view: pet.reminder.view)
                        check(!pet.reminder.view.hasMotion, "nonanimated themed reminder is still: " + style.rawValue)
                    }
                    pet.reminder.hide()
                    check(!pet.reminder.view.hasMotion, "hidden reminder cancels child animations: " + style.rawValue)
                }

                for i in 0..<10 {
                    setCompanionAppearance(i.isMultiple(of: 2) ? .astralKitty : .kitsune)
                    check(LivingCompanionAtlas.cachedSpiritCount <= 1, "rapid 10x spirit switch preserves capacity <= 1")
                    await wait(0.08)
                }
                setCompanionAppearance(.astralKitty)
                await waitForAtlas(.astralKitty)
                check(LivingCompanionAtlas.cachedSpiritCount == 1 && pet.livingAtlasDecodedBytes <= 4 * 1024 * 1024,
                      "rapid 10x spirit switch settles cleanly with single <= 4 MiB atlas")
                check(lastAttempt == requests, "appearance changes never request quota")

                // Companion runs independently in MenuBar and Island modes too!
                setDisplayMode(.menuBar); updateCompanion(); await wait()
                check(!bar.panel.isVisible && quotaStatusItem != nil && pet.panel.isVisible,
                      "decoupled living spirit stays active alongside menuBar mode")
                setDisplayMode(.island); updateCompanion(); await wait()
                check(panel.isVisible && !bar.panel.isVisible && quotaStatusItem == nil && pet.panel.isVisible,
                      "decoupled living spirit stays active alongside island mode")
                setDisplayMode(.sidebar); updateCompanion(); await wait()

                // Interactive gestures, double-click -> Dashboard, toys, & energy discipline
                pet.setAppearance(.kitsune); await waitForAtlas(.kitsune)
                pet.setRoamMode(.edgeRoam)
                if pet.companionActivitiesEnabled { pet.toggleCompanionActivities() }
                pet.triggerNapNow()
                check(!pet.hasActiveFrameTimer && !pet.hasScheduledWakeTimer, "disabled daily activities hold zero wake timers")
                pet.toggleCompanionActivities()
                check(!pet.hasActiveFrameTimer && pet.hasScheduledWakeTimer, "enabled daily activities schedule one tolerant wake timer without spinning 30Hz")
                if !pet.interactiveCompanionEnabled { pet.toggleInteractiveCompanion() }

                pet.interactWithCompanion(clickCount: 1, at: 100.0)
                check(pet.hasActiveFrameTimer, "single tap pokes living spirit and starts 30Hz burst")
                pet.interactWithCompanion(clickCount: 1, at: 100.4)
                pet.interactWithCompanion(clickCount: 1, at: 100.8)
                pet.interactWithCompanion(clickCount: 1, at: 101.2)
                if case .scamperFlee = pet.livingState { check(true, "4th poke triggers full-speed scamper flee") }
                else { check(false, "4th poke triggers full-speed scamper flee") }
                capture("living-kitsune-flee", view: pet.surface)

                // Double click opens unified All-in-One Dashboard!
                pet.interactWithCompanion(clickCount: 2); await wait(0.35)
                check(dashboardPanel?.isVisible == true && !pet.hasActiveFrameTimer && !pet.hasCompanionCaption,
                      "double click living spirit opens unified dashboard and pauses 30Hz timer")
                closeDashboard()

                // Physical toy throw (.orb and .treat)
                pet.throwToy(.orb); await wait(0.25)
                check(pet.hasToyPanel && pet.hasActiveFrameTimer, "throwing starlight orb spawns ToyPanel and wakes 30Hz burst")
                capture("living-kitsune-orb", view: pet.surface)
                pet.throwToy(.treat); await wait(0.25)
                check(pet.hasToyPanel && pet.hasActiveFrameTimer, "throwing starry treat spawns ToyPanel")

                // Immediate nap -> 0 Hz rest & toy dismissed
                pet.triggerNapNow()
                check(pet.livingState == .curledSleep && !pet.hasActiveFrameTimer && !pet.hasToyPanel,
                      "nap immediately stops 30Hz timer and dismisses toy")

                // Quota mood strict isolation
                pet.triggerQuotaMood(.unknown)
                check(pet.livingState == .restingSit, "unknown quota never triggers 0% flop")
                await wait(1.5)
                check(!pet.hasActiveFrameTimer, "unknown quota question-mark FX auto-drops back to 0Hz")
                pet.triggerQuotaMood(.zero)
                check(pet.livingState == .quotaFlopped && !pet.hasScheduledWakeTimer,
                      "real 0% quota triggers pancake flop with zero wake timer")
                await wait(1.6)
                check(pet.livingState == .quotaFlopped && !pet.hasActiveFrameTimer && !pet.hasScheduledWakeTimer,
                      "real 0% pancake flop settles permanently to 0Hz frame timer")
                capture("living-kitsune-zero", view: pet.surface)
                pet.triggerQuotaMood(.full)
                check(pet.hasActiveFrameTimer, "100% quota mood wakes zoomies burst")

                pet.setRoamMode(.stayPut)
                check(!pet.hasActiveFrameTimer && !pet.hasScheduledWakeTimer && pet.roamMode == .stayPut,
                      "stayPut mode stops active roam and cancels wake timer")

                // Reduced motion kills all timers
                pet.setRoamMode(.edgeRoam); pet.throwToy(.orb)
                suppressMotion = true; updateCompanion()
                check(!pet.hasActiveFrameTimer && !pet.hasScheduledWakeTimer && !pet.hasToyPanel,
                      "reduced motion immediately kills 30Hz timer, wake timer, and toys")
                suppressMotion = false; updateCompanion()

                // Window pinning overrides headline metric safely without touching network
                let agID = QuotaTarget.antigravity.id
                focusPreferences.togglePin(windowID: "demo-0", accountID: agID)
                check(headlineRemaining(for: .antigravity) == 95.0, "pinning primary window elevates headline metric from min(42) to 95")
                focusPreferences.togglePin(windowID: "demo-0", accountID: agID)

                pet.setEnabled(false); pet.hide()
                check(!pet.hasActiveFrameTimer && !pet.hasScheduledWakeTimer && !pet.hasToyPanel && !pet.hasCompanionCaption && LivingCompanionAtlas.cachedSpiritCount == 0,
                      "disabled living spirit retains zero timers, toys, captions, or GPU atlases")
                check(lastAttempt == requests, "living spirit interactions never request account data")
            }

            if CommandLine.arguments.contains("--benchmark") {
                pet.setEnabled(false)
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
