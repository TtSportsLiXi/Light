# Speed Ambient 0.4.0 — Smart Drive for iPhone

原生 SwiftUI / Core Bluetooth / Core Location；iOS 16 以上，iPhone arm64。
使用獨立 speed-ambient-ios 分支，不修改既有 GitHub Pages 網頁。

## 功能

- BLE 掃描、選擇裝置、服務探索與本機 JSON 診斷。
- 僅向 FFFF / FF01 傳送 E1 01 場景指令；波浪需手動測試並目視確認，流光與呼吸未驗證前以波浪替代。
- 五種駕駛狀態：停等、起步、加速、巡航、減速。三色、動畫速度、亮度、方向與 3/5/7 秒配色過渡。
- 完整 53 秒模擬；實際行駛使用 GPS，無可靠資訊或資料逾時即停送指令。
- 背景定位與 bluetooth-central，須取得 iOS 權限，非保證永久背景運行。強制關閉 App 後不會繼續。藍牙失聯有限次重連。
- 不上傳 GPS 座標或裝置資料，不修改韌體。

## 安裝

GitHub Actions 以 macOS / Xcode 產生 SpeedAmbient-v0.4.0-unsigned.ipa。
解壓 Actions 產物後，使用 Sideloadly / AltStore 等工具以你自己的 Apple 帳號簽署、安裝。
未簽署 IPA 不能直接安裝。依 iOS 版本和簽署方式可能需啟用開發者模式。
請勿在 GitHub 上傳 Apple 帳號密碼、簽署憑證或 provisioning profile。

## 測試

停車時，關閉 ZENGGE，從藍牙頁面連線，選智慧駕駛，測試波浪 / 流光 / 呼吸並逐一確認。
先用完整模擬，再使用 GPS。開啟定位權限，啟用智慧駕駛後測試切到背景、鎖定及重新回前景。
控制器指令以已實測的網頁波浪實作為基礎；原生版本、新特效、背景效果須由實體裝置驗證。
