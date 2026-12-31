# bbt.

Personal finance app for Botswana: upload a bank statement → see where your money goes.

## Features
- Sign up / sign in / password reset (Supabase Auth)
- Upload PDF or CSV statements (password-protected PDFs supported). The file is read on the phone; only transactions are saved.
- Multi-month view, month-by-month breakdown, charts, monthly budgets per category
- Learning categoriser: corrections are saved to your account and train an on-device Naive Bayes model

## Backend (Supabase, free tier)
1. Create a project at supabase.com.
2. SQL Editor → paste `supabase/schema.sql` → Run, then `005_security.sql`, `006_splits_and_deletion.sql`, `007_merchants.sql` and `008_file_names.sql`. (Existing project: run only the numbered files you haven't run yet.)
3. Put the Project URL and publishable key in `lib/config.dart`.
4. Monitor users: Authentication → Users. Data: Table Editor. Activity: `events` table, or `select * from admin_overview;` in the SQL editor.

## Code map
- `lib/services/backend.dart` – every database call
- `lib/data/statement_parser.dart` – PDF/CSV → transactions
- `lib/data/smart_categorizer.dart` – learning categoriser; `categorizer.dart` – keyword rules
- `lib/data/finance_assistant.dart` – answers questions; `assistant_setswana.dart` adds Setswana and mixed questions
- `lib/data/intent_model.dart` – runs the question model on the phone (trained in the bbt-ai project; `python src/export.py` there rebuilds `assets/intent_model.json`)
- `lib/data/spending_store.dart` – app state and all the maths
- `lib/screens/` – UI

## Run
```
flutter pub get
flutter test
flutter run
```
Android APKs are built by GitHub Actions on every push: https://github.com/Juniorcarl/bbt/releases/latest/download/bbt.apk
