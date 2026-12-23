# Card Contacts

Offline mobile app (Flutter) that scans a business card and saves its people
into a local contact list: names, phone numbers, emails, company, job title,
website, address and social handles (LinkedIn, Instagram, X/Twitter,
Facebook, YouTube, WhatsApp, Telegram, UPI and more).

## How it works

1. Tap the **+** button, then photograph the front and back of the card.
2. The phone reads the text and any QR code (vCard or website link).
3. Check the details. A card with two or more people gets one section each,
   and each number goes to the name it is printed under.
4. Save. All contacts are kept on the phone in `contacts.json`.

## Bulk upload

Tap **Bulk upload**, choose many card photos from the gallery (one card in each
photo), check the list and tap **Save**. Photos are read one at a time. A photo
that names only the business joins the photo naming its owner when both show the
same business name, email domain or website. A card with no phone number, email
or social handle is rejected, and so is a duplicate that adds nothing new. Tap a
card in the list to correct it.

A contact is saved only with a name and at least one phone number, email or
social handle. This applies to single scans, bulk upload and editing.

## One person, one contact

A scan is added to a saved contact when:

- a number or email matches and the names agree, or
- a number matches and the names differ only by a misread letter, or
- the full name is identical.

A shared office number or company email does not join two different names.
The review screen shows **Add to ... (already saved)**, which can be turned off.

## Offline and private

- Android: the PP-OCRv5 text models (English) run on ONNX Runtime and Google
  ZXing reads QR
  codes. Everything is **bundled** in the app. No model download
  and no Google Play Services needed.
- iOS: Apple Vision framework (built into iOS) reads the text and the QR code.
- Phone numbers are checked with libphonenumber metadata inside the Dart code.
- No network calls at all. The release Android app does not ask for the
  INTERNET permission.
- The contact list stays in the app's own folder on the device.

## Project layout

- `lib/main.dart` - app entry.
- `lib/screens/contacts_screen.dart` - contact list with the + button.
- `lib/screens/scan_flow_screen.dart` - front photo, back photo, reading.
- `lib/screens/bulk_upload_screen.dart` - many photos at once.
- `lib/services/card_sides.dart` - joining business and owner sides.
- `lib/services/upload_plan.dart` - matching people within one upload.
- `lib/screens/review_screen.dart` - editable fields, other options found,
  scanned text, save.
- `lib/services/ocr_service.dart` - Dart side of the `card_contacts/ocr`
  channel.
- `lib/services/card_parser.dart` - name, phone and email extraction rules
  (pure Dart, offline).
- `lib/services/region.dart` - country from the phone's region setting.
- `lib/services/card_details.dart` - several people per card, company, title,
  website, address.
- `lib/services/contact_merger.dart` - same-person matching and merging.
- `lib/data/contact_store.dart` - local JSON storage.
- `android/.../CardOcrBridge.kt` - Android OCR and QR bridge.
- `ios/Runner/AppDelegate.swift` - iOS Vision bridge.
- `test/` - parser, storage and widget tests.

- The Android reader is tuned for printed English. Handwriting is less
  reliable, so check handwritten values.

## Text anywhere on the photo

Labels like `Name:-`, `email:-` or `Phone Num:-` are used to find each value,
so the text does not need to be aligned or printed. Handwritten notes work too:

- Letter case is fixed (`mohit dholiya` becomes `Mohit Dholiya`).
- A value can be on the same line, on the next line, or on the line above.
- Emails split over lines are joined (`mohit dholiya438` + `@gmailcom`).
- Common OCR slips are repaired (`@gmailcom`, `@gmaicom`, `gmail.corn`, letter O
  in a number).
- `GST Number`, `Invoice No` and `PIN` lines are not taken as phone numbers.

## Accuracy tips

- Fill the frame with the card, use good light, and avoid glare.
- Phone and email are checked, so they are the most reliable fields.
- The name is picked by layout rules (large text near the top, name-like
  words). Check it on the review screen; other name options appear as chips.
- A QR code on the back that holds a vCard gives exact values.
- Numbers and emails broken over two lines are joined back together.

## Build and run

You need Flutter 3.50 or newer.

- **Android**: install Android Studio (SDK + JDK), then

  ```sh
  flutter pub get
  flutter run
  ```

  Building the APK needs the ZXing and ONNX Runtime libraries, which Gradle downloads once
  during the build. The app itself needs no internet.

- **iOS**: needs a Mac with Xcode. Open `ios/Runner.xcworkspace` (or run
  `flutter run`). Camera and photo library permission texts are already in
  `ios/Runner/Info.plist`.

- **Checks**:

  ```sh
  flutter analyze
  flutter test
  ```

- **Smallest Android APK** (about 26 MB, for current 64-bit phones):

  ```sh
  flutter build apk --release --split-per-abi --target-platform android-arm64 \
    --obfuscate --split-debug-info=build/symbols
  ```
