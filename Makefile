XCODEPROJ := QuickBuy.xcodeproj
SCHEME := QuickBuy
CONFIGURATION := Debug
DERIVED_DATA := tmp/DerivedData
APP := $(DERIVED_DATA)/Build/Products/$(CONFIGURATION)-iphonesimulator/QuickBuy.app
IOS_APP := $(DERIVED_DATA)/Build/Products/$(CONFIGURATION)-iphoneos/QuickBuy.app
BUNDLE_ID := com.bannzai.QuickBuy
# Firebase の設定ファイル。リポジトリに入れない (.gitignore) ため、手元に無ければ Firebase CLI で書き出す
# (手順: firebase-project-setup skill「アプリの Firebase 設定ファイル」。CI は scripts/restore-google-service-info-plist.sh で secret から書き出す)
FIREBASE_PROJECT := quickbuy-app-prod
FIREBASE_IOS_APP_ID := 1:916145290189:ios:6052f313a11d7b2736e284
GOOGLE_SERVICE_INFO_PLIST := QuickBuy/GoogleService-Info.plist
SIMULATOR_UDID ?= $(shell SCRIPT_QUIET=1 sim-boot | sed -n 's/^DEVICE_UDID=//p' | tail -n 1)
DESTINATION ?= platform=iOS Simulator,id=$(SIMULATOR_UDID)

.PHONY: build-ios device install-device ios test clean

$(GOOGLE_SERVICE_INFO_PLIST):
	firebase apps:sdkconfig IOS $(FIREBASE_IOS_APP_ID) --project $(FIREBASE_PROJECT) --out $@

# Simulator 向けビルド。generic destination なら simulator の起動なしでビルドできる
# 署名の設定は変えない (.github/workflows/simulator-session.yml の「Simulator 用 Debug ビルド」と同じ)。CODE_SIGNING_ALLOWED=NO にすると
# App Group の entitlement が付かず、起動すると「お気に入りの保存先を開けません」になる (2026-11-19 に simtunnel で確認)
build-ios: $(GOOGLE_SERVICE_INFO_PLIST)
	xcodebuild -project $(XCODEPROJ) -scheme $(SCHEME) -configuration $(CONFIGURATION) -derivedDataPath $(DERIVED_DATA) -destination 'generic/platform=iOS Simulator' build

# 実機向けビルド。code signing が必要なため、provisioning profile の自動生成とこの Mac へのデバイス登録を CLI から行えるようにする
device: $(GOOGLE_SERVICE_INFO_PLIST)
	xcodebuild -project $(XCODEPROJ) -scheme $(SCHEME) -configuration $(CONFIGURATION) -derivedDataPath $(DERIVED_DATA) -destination 'generic/platform=iOS' -allowProvisioningUpdates -allowProvisioningDeviceRegistration build

# 実機ビルドを実機にインストールして起動する。インストール先の解決順と自動解決の条件は scripts/resolve-ios-device.sh のヘッダー
install-device: device
	@set -e; \
	device=$$(scripts/resolve-ios-device.sh "$(DEVICE)" "$(IOS_DEVICE_UDID)" tmp/devices.json); \
	xcrun devicectl device install app --device "$$device" "$(IOS_APP)"; \
	xcrun devicectl device process launch --device "$$device" $(BUNDLE_ID)

# Simulator 向けビルドを sim-boot で起動したプロジェクト固有の simulator にインストールして起動する
ios: build-ios
	@set -e; \
	simulator_udid="$(SIMULATOR_UDID)"; \
	[ -n "$$simulator_udid" ] || { echo "Error: sim-boot で simulator を解決できません (sim-boot が PATH にあるか確認するか、SIMULATOR_UDID=<UDID> を指定してください)" >&2; exit 1; }; \
	xcrun simctl install "$$simulator_udid" $(APP); \
	xcrun simctl launch "$$simulator_udid" $(BUNDLE_ID)

test: $(GOOGLE_SERVICE_INFO_PLIST)
	@set -e; \
	destination="$(DESTINATION)"; \
	[ -n "$$destination" ] && [ "$$destination" != "platform=iOS Simulator,id=" ] || { echo "Error: sim-boot で simulator を解決できません (sim-boot が PATH にあるか確認するか、DESTINATION='<destination>' または SIMULATOR_UDID=<UDID> を指定してください)" >&2; exit 1; }; \
	xcodebuild -project $(XCODEPROJ) -scheme $(SCHEME) -derivedDataPath $(DERIVED_DATA) -destination "$$destination" CODE_SIGNING_ALLOWED=NO test

clean:
	rm -rf $(DERIVED_DATA)

# 引数なしの make で ios を実行する (人が手で動作確認するための入口。検査・テストは CI が行う)
.DEFAULT_GOAL := ios

# build-ios と test は同じ DerivedData を使うため、-j 指定でも並列に起動させない (各 target は xcodebuild 1 本で、make 側の並列化で速くなるものは無い)
.NOTPARALLEL:
