# Speed Ambient 0.1.0

iPhone BLE 診斷與車速顏色預覽（繁體中文）。iOS 16 以上。

- 啟動後自動掃描 BLE，將每個觀察到的裝置最近廣播、RSSI、時間與 iOS UUID 儲存於 App 本地。
- 可搜尋 控制器名稱或廣播資料，或切換疑似燈具篩選。
- 僅在使用者選擇「連線並探索服務」後，探索該裝置的 GATT Service / Characteristic UUID 和屬性。若需要，手動讀取可讀特徵值。
- 每個裝置可以匯出 JSON，分享前請確認裝置正確。App 無網路上傳功能。
- iOS Core Bluetooth 使用裝置 UUID，而非公開原始 MAC；裝置廣播若包含廠商資料則另行列出。
- 車速預覽提供滑桿及 GPS 真實速度（使用中定位），不儲存定位、不發送燈光指令。
- 本版不包含 BLE 寫入、修改控制器設定、背景車速控制。需取得控制器診斷後再加入實際控制協議。

## 安裝

下載 GitHub Actions 的 SpeedAmbient-v0.1.0-IPA 產物，解壓縮後以 Sideloadly 或同類工具簽署
SpeedAmbient-v0.1.0-unsigned.ipa 並安裝。iOS 可能要求開啟開發者模式。
免費個人簽署通常需要每 7 天續簽。此檔未經 Apple 簽署，不能直接點擊安裝。

## 測試

請停車操作。氣氛燈通電、先關閉 ZENGGE，打開 Speed Ambient 並允許藍牙。
選取相符裝置，探索完成後匯出該裝置 JSON 給開發者。如找不到控制器，可依廣播與訊號強度辨識；不應連線至非本人裝置。
