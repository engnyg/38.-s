# 多喇叭同步（BTSync）

用多支 iPhone，各接一個藍牙喇叭，同步播放同一首歌，或直播其他 App 的聲音。

## 為什麼需要多支手機

iOS 沒有公開 API 讓第三方 App 把聲音同時送到多個一般藍牙喇叭，一支 iPhone 做不到。
所以這個 App 讓每支手機負責一個喇叭，再透過 Wi-Fi 對時、同時開播。

## 安裝

需要 Mac 與 Xcode 16 以上，手機需 iOS 17 以上。

1. 打開 `BTSync.xcodeproj`。
2. 在 target 的 Signing & Capabilities 選你的 Team，把 Bundle Identifier `com.example.BTSync` 改成自己的。
3. 安裝到每一支 iPhone。第一次開啟時要允許「區域網路」權限。

模擬器沒有藍牙喇叭，實際效果要用實機測。

### 沒有 Mac：用 Windows 側載

GitHub Actions 每次編譯都會產出未簽章的 IPA。

1. 到 repo 的 Actions 頁面，打開最新一次成功的 Build，下載 `BTSync-unsigned-ipa` 並解壓縮，得到 `BTSync-unsigned.ipa`。
2. 在 Windows 安裝 [Sideloadly](https://sideloadly.io)。它需要 Apple 官網版的 iTunes 與 iCloud，Microsoft Store 版要先移除。
3. 用 USB 接上 iPhone 並按「信任」，把 IPA 拖進 Sideloadly，輸入 Apple ID 後開始安裝。Sideloadly 是第三方工具，擔心帳號安全可以另開一個 Apple ID。
4. iPhone 上到「設定 → 隱私權與安全性 → 開發者模式」開啟；到「設定 → 一般 → VPN 與裝置管理」信任你的開發者憑證。
5. 每支手機重複安裝。免費 Apple ID 簽的 App 7 天後失效，要重裝。

## 使用

1. 每支 iPhone 在「設定 → 藍牙」各連一個喇叭。
2. 所有手機連同一個 Wi-Fi。
3. 一支按「建立房間」，其他按「加入房間」。
4. 房主按「使用測試節拍音」再播放，各手機調「延遲補償」到聽不出回音。設定會依喇叭名稱記住。
5. 房主從「檔案」選音樂播放。

房主的手機也會出聲，所以它也要接喇叭。

## 直播其他 App 的聲音

1. 房主按「直播其他 App 的聲音」，按錄製按鈕，選「多喇叭直播」並開始。
2. 其他手機加入名稱為「直播-xxxx」的房間。
3. 房主切到音樂或影片 App 播放。

這個模式的限制：

- **房主手機不能當喇叭。** 它的聲音是其他 App 直接播出的，iOS 不讓我們延後或靜音，會比其他喇叭早約 1 秒。兩個喇叭需要三支手機。
- 影片畫面會比喇叭聲音早約 1 秒。
- 有版權保護的 App 可能只錄到靜音。
- 用 Sideloadly 安裝時不要移除 App Extension，否則選單裡找不到「多喇叭直播」。

## 限制

- 藍牙延遲因喇叭而異，系統回報的數值不一定準，第一次使用需要手動微調。
- 檔案模式只能播放「檔案」裡沒有 DRM 的音檔（MP3、M4A、WAV 等，200 MB 以內）。
- 使用中讓 App 保持在前景（App 會防止螢幕自動鎖定），背景時的連線不保證維持。
- 房間沒有密碼，同一網路上的人都能加入。建議只在信任的網路使用。

## 運作方式

1. 成員用 ping/pong 估計和房主的時鐘差，取來回最短的樣本。
2. 房主把音檔傳給成員。
3. 房主宣告「在某個時間點應播到第幾秒」，各手機扣掉自己的喇叭延遲後排程播放。中途加入的會自動跳到目前進度。

## 開發

`Shared/Core` 不依賴 Apple 框架，可在 macOS 或 Linux 上執行 `swift test`。
