import UIKit
import UserNotifications
import AppMetricaCore
import YandexMobileAds

// Called by the Godot exported project's embedded plugin startup hook.
@_cdecl("meadow_install_rewarded")
public func meadowInstallRewarded() {
    DispatchQueue.main.async { MeadowRewarded.shared.install() }
}

@MainActor
private final class MeadowRewarded: NSObject, RewardedAdDelegate {
    static let shared = MeadowRewarded()
    private lazy var loader = RewardedAdLoader()
    private var ad: RewardedAd?
    private var watch: DispatchSourceFileSystemObject?
    private var active = ""
    private var earned = false
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("Meadow-" + UUID().uuidString, isDirectory: true)

    // Watch only this app's ephemeral request directory, with no background timer.
    func install() {
        guard watch == nil else { return }
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        catch { return }
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in self?.receive() }
        source.setCancelHandler { close(fd) }
        watch = source
        source.resume()
        setenv("MEADOW_ADS_DIR", folder.path, 1)
    }

    private func request() -> String? {
        try? String(contentsOf: folder.appendingPathComponent("request"), encoding: .utf8)
    }

    private func reply(_ status: String) {
        guard !active.isEmpty, request() == active else { return }
        let token = String(active.prefix { $0 != " " })
        try? (token + " " + status).write(to: folder.appendingPathComponent("response"), atomically: true, encoding: .utf8)
    }

    private var alertGeneration = 0
    private func handleReminders() {
        let url = folder.appendingPathComponent("alerts.json")
        guard let data = try? Data(contentsOf: url),
              let plan = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rows = plan["events"] as? [[String: Any]] else { return }
        try? FileManager.default.removeItem(at: url)
        let center = UNUserNotificationCenter.current()
        let ids = (0..<4).map { "meadow.local.\($0)" }
        alertGeneration += 1
        let generation = alertGeneration
        let requests = rows.prefix(4).enumerated().compactMap { i, row -> UNNotificationRequest? in
            guard let body = row["body"] as? String, let delay = row["delay"] as? NSNumber else { return nil }
            let content = UNMutableNotificationContent()
            content.sound = .default
            content.title = plan["title"] as? String ?? "Honey Meadow"
            content.body = body
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(120, delay.doubleValue), repeats: false)
            return UNNotificationRequest(identifier: ids[i], content: content, trigger: trigger)
        }
        let schedule = {
            guard generation == self.alertGeneration else { return }
            let unused = Array(ids.dropFirst(requests.count))
            if !unused.isEmpty { center.removePendingNotificationRequests(withIdentifiers: unused) }
            for request in requests {
                center.add(request) { error in
                    if let error = error { NSLog("Meadow local reminder: %@", error.localizedDescription) }
                }
            }
        }
        let marker = folder.appendingPathComponent("request-alerts")
        if plan["ask"] as? Bool == true || FileManager.default.fileExists(atPath: marker.path) {
            try? FileManager.default.removeItem(at: marker)
            center.requestAuthorization(options: [.alert, .sound]) { granted, error in
                if let error = error { NSLog("Meadow authorization: %@", error.localizedDescription) }
                if granted { DispatchQueue.main.async { schedule() } }
            }
        } else {
            schedule()
        }
    }

    private var activated = false
    private var analytics = false
    private var videos = false

    private func updatePrivacy() {
        let path = folder.appendingPathComponent("privacy")
        guard let data = try? Data(contentsOf: path),
              let choices = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              choices["terms"] as? Bool == true else { return }
        try? FileManager.default.removeItem(at: path)
        analytics = choices["analytics"] as? Bool ?? false
        videos = choices["ads"] as? Bool ?? false
        YandexAds.setLocationTracking(false)
        YandexAds.setUserConsent(videos)
        if analytics && !activated, let config = AppMetricaConfiguration(apiKey: "82522863-bed6-43fb-b039-05ba7b7f1fcc") {
            config.locationTracking = false
            AppMetrica.activate(with: config)
            activated = true
        }
        if activated { AppMetrica.setDataSendingEnabled(analytics) }
    }

    private func receive() {
        updatePrivacy()
        handleReminders()
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in files.sorted() where name.hasPrefix("event-") {
            let url = folder.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url),
                  let event = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let title = event["name"] as? String,
                  let fields = event["params"] as? [String: Any] else { continue }
            try? FileManager.default.removeItem(at: url)
            guard analytics && activated else { continue }
            AppMetrica.reportEvent(name: title, parameters: fields, onFailure: nil)
        }
        guard videos, let command = request(), command != active else { return }
        let parts = command.split(separator: " ")
        guard parts.count == 2, ["R-M-20764211-1", "R-M-20764211-2", "R-M-20764211-3", "R-M-20764211-4", "R-M-20764211-5"].contains(String(parts[1])) else { return }
        active = command
        earned = false
        let config = AdRequest(adUnitID: String(parts[1]))
        loader.loadAd(with: config) { [weak self] result in
            guard let self, self.videos, self.active == command, self.request() == command else { return }
            guard case .success(let loaded) = result,
                  UIApplication.shared.applicationState == .active,
                  let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                    .first(where: { $0.activationState == .foregroundActive }),
                  let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController,
                  root.presentedViewController == nil else {
                self.reply("failed")
                return
            }
            self.ad = loaded
            loaded.delegate = self
            self.reply("shown")
            loaded.show(from: root)
        }
    }

    func rewardedAd(_ rewardedAd: RewardedAd, didReward reward: Reward) {
        guard rewardedAd === ad, !earned else { return }
        earned = true
        reply("earned")
    }

    func rewardedAd(_ rewardedAd: RewardedAd, didFailToShow error: Error) {
        guard rewardedAd === ad else { return }
        if !earned { reply("failed") }
        ad = nil
    }

    func rewardedAdDidDismiss(_ rewardedAd: RewardedAd) {
        guard rewardedAd === ad else { return }
        if !earned { reply("dismissed") }
        ad = nil
    }

    func rewardedAdDidShow(_ rewardedAd: RewardedAd) {}
    func rewardedAdDidClick(_ rewardedAd: RewardedAd) {}
    func rewardedAd(_ rewardedAd: RewardedAd, didTrackImpression impressionData: ImpressionData?) {}
}
