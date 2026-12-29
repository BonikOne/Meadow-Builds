import UIKit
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
        if let config = AppMetricaConfiguration(apiKey: "82522863-bed6-43fb-b039-05ba7b7f1fcc") {
            config.locationTracking = false
            AppMetrica.activate(with: config)
        }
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

    private func receive() {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in files.sorted() where name.hasPrefix("event-") {
            let url = folder.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url),
                  let event = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let title = event["name"] as? String,
                  let fields = event["params"] as? [String: Any] else { continue }
            try? FileManager.default.removeItem(at: url)
            AppMetrica.reportEvent(name: title, parameters: fields, onFailure: nil)
        }
        guard let command = request(), command != active else { return }
        let parts = command.split(separator: " ")
        guard parts.count == 2, ["R-M-20764211-1", "R-M-20764211-2"].contains(String(parts[1])) else { return }
        active = command
        earned = false
        let config = AdRequest(adUnitID: String(parts[1]))
        loader.loadAd(with: config) { [weak self] result in
            guard let self, self.active == command, self.request() == command else { return }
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
