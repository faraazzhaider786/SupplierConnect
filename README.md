# Supplier Connect

A Flutter app for Supplier Connect onboarding and shop operations.

The app includes the onboarding and authentication screens, shop/wholesaler
registration, and 30 connected business screens: dashboard, notifications,
supplier marketplace and ordering, inventory and stock adjustments, sales and
receipts, AI stock suggestions, profile, settings, and reports. The business
screens use the design system's navy, green, and neutral palette and share a
five-item bottom navigation bar.

Wholesaler accounts open a separate 14-screen workspace for the product
catalog, incoming orders, delivery management, customer accounts, business
reports, profile, and settings. Shop-owner navigation remains separate.

Firebase Authentication is connected for email/password accounts and email
password resets. Registration does not send email or SMS verification codes;
the phone number is saved as profile data. Returning users sign in with their
email and password. Account and business profile fields are stored in Cloud
Firestore. Passwords are handled by Firebase Authentication and are never
written to Firestore.

Business workspaces load account-owned data from Firestore. The app uses the
`users`, `products`, `orders`, `inventory`, `inventory_ledger`, `sales`,
`customers`, and `customer_payments` collections. Product availability and
order status are shared between the wholesaler and shop-owner accounts; stock,
sales, and payment history are scoped to their owner. Empty
collections display empty states instead of sample business records. Account
passwords remain in Firebase Authentication only.

Orders, inventory changes, sales and AI proposals go through the backend, which
checks prices, stock, minimum orders and ownership. Firestore rules block the
app from writing orders, inventory, sales and stock ledger entries directly.

Order statuses are New, Confirmed, Preparing, Dispatched, Delivered, Partially
Received, Received, Rejected and Cancelled. They are defined once in
`functions/utils/orderStatus.js`. Wholesaler stock is reduced when an order is
accepted, and put back if the accepted order is cancelled. Shop stock increases
only by the quantities the owner confirms. When a shop closes an order with
items missing, those items go back to the wholesaler and off the bill.

Shop sales are cash sales. Customer accounts exist only on the wholesaler side,
for the shops that order from them.

Not implemented: phone push notifications (notifications appear inside the
app), product images, receipt printing, sale returns and online payment.

Manual and voice sale confirmations use the authenticated Functions backend.
The backend writes the `sales` record, decrements shop inventory, updates
`totalUnitsSold`, `salesCount`, and `lastSoldAt`, and appends the sale movement
to `inventory_ledger` in one Firestore transaction. A sale document ID is the
idempotency key; retrying the same request ID and payload does not apply the
stock movement again. Client-created sales and sale ledger movements are
blocked by Firestore rules. Other ledger entries use
`movementType` `opening_stock`, `order_received`, `damaged` or `adjustment`.
Sale documents include `source`, `idempotencyKey`, a payload hash, and item
snapshots; inventory sales counters are initialized when first updated. Voice
sale confirmation uses the saved retail price and requires one to be set for
each item.

## Demo data

`populate_database.bat` fills the database with four wholesalers, four shops, 40
products, five weeks of sales, orders and payments. Every record is marked
`demoSeed: 'demo_v1'`, and `node functions\scripts\seedDemoData.js --remove`
deletes only those. The logins are saved in `demo_accounts.txt`, which git
ignores.

## Forecast test data

`functions/scripts/seedAlAmdinaForecastSales.js` can create seven labeled,
synthetic daily sales records for each product in Al Amdina's inventory. It
writes only to the separate `forecast_test_sales` collection; it does not
change real sales, inventory, or stock movements. The script skips records
already created by this seed and refuses to overwrite unrelated documents.

The script uses Application Default Credentials for the configured Firebase
project. After authenticating with an account that can read the shop and
inventory and write Firestore documents, run this from the project root to
preview the target and generated week:

```powershell
node functions\scripts\seedAlAmdinaForecastSales.js
```

Add `--apply` to create the fixtures. They are deliberately kept separate from
production sales and should only be consumed by forecast tests.

## Voice sales backend

The Node.js API in `functions/` provides `POST /sales/voice/preview` and
`POST /sales/voice/confirm`. Both routes verify the signed-in Firebase ID token
and use only that shop's inventory. Gemini credentials belong on the backend,
never in Flutter.

### Set-up: API on Vercel

The API runs on Vercel's free Hobby plan (personal, non-commercial use).
Firebase Authentication and Cloud Firestore stay online. To deploy:

1. Put `GEMINI_API_KEY` in `functions/.env`.
2. In the Firebase console, open Project settings, Service accounts, and
   generate a new private key. Leave the file in Downloads. Never share it or
   add it to the project.
3. Double-click `deploy_vercel.bat`. It signs in to Vercel, saves the keys
   there, deploys the API and the database rules, and builds the release app.

The app uses `https://supplier-connect-api-fh786.vercel.app` by default.

### Local development: API on your computer

The API runs on your computer. Firebase Authentication and Cloud Firestore run
online. This does not need the paid Blaze plan.

Do this once, and again whenever the rules or indexes change:

```powershell
npm --prefix functions install
firebase deploy --only firestore --project supplierconnect-ead23
```

Keep `GEMINI_API_KEY` in `functions/.env`. Then start the API and leave this
terminal open while anyone uses the app:

```powershell
npm --prefix functions run start:functions
```

In a second terminal, start the app:

```powershell
flutter run --dart-define=VOICE_SALES_API_BASE_URL=http://127.0.0.1:5001/supplierconnect-ead23/us-central1/api
```

An Android phone or emulator also needs `connect_phone.bat` running. It passes
the API through the USB cable and connects again when the cable is replugged.
`run_on_phone.bat` does all of these steps in one go.

Sales, orders, inventory changes and AI features stop when the API is not
running. Login, product lists and reports still work. Everything saved in this
set-up is **live** Firestore data.

### Test without live data

`npm --prefix functions start` runs Auth, Firestore and the API as emulators.
Then, for an Android emulator with `connect_phone.bat` running:

```powershell
flutter run --dart-define=USE_FIREBASE_EMULATORS=true --dart-define=FIREBASE_EMULATOR_HOST=10.0.2.2 --dart-define=VOICE_SALES_API_BASE_URL=http://127.0.0.1:5001/supplierconnect-ead23/us-central1/api
```

## Firebase setup

The app is configured for the `supplierconnect-ead23` Firebase project on
Android, iOS, and web. Before testing authentication and profile storage:

1. In Firebase Console, enable Email/Password under Authentication >
   Sign-in method.
2. Use the Standard edition and default database in `asia-south1` (Mumbai).
   For a free-tier setup, leave backups and other paid add-ons disabled and
   monitor Firebase usage limits.
3. Deploy Firestore security rules and indexes with
   `firebase deploy --only firestore --project supplierconnect-ead23`.

## Run

```sh
flutter pub get
flutter run
```

## Test

`run_all_tests.bat` runs everything below and saves the results in
`test_results`. `check_live_app.bat` tests the deployed backend with the demo
accounts.

```sh
npm --prefix functions run test:suites
flutter analyze
flutter test
npm --prefix functions test
```
