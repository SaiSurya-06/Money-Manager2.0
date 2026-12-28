// The CREATE statements of a schema 24 database (what a fresh install of the previous
// release creates), taken from AppDatabase at the audited commit. Do not edit by hand.
const schema24 = <String>[
  r'''
      CREATE TABLE user_profile (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        preferred_currency TEXT NOT NULL,
        pin_hash TEXT NOT NULL,
        biometric_enabled INTEGER NOT NULL DEFAULT 0,
        theme_preference TEXT NOT NULL DEFAULT 'dark',
        reminder_enabled INTEGER NOT NULL DEFAULT 1,
        reminder_time TEXT NOT NULL DEFAULT '20:00'
      )
    ''',
  r'''
      CREATE TABLE account (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        type TEXT NOT NULL,
        balance REAL NOT NULL DEFAULT 0.0,
        balance_minor INTEGER NOT NULL DEFAULT 0,
        initial_balance REAL NOT NULL DEFAULT 0.0,
        initial_balance_minor INTEGER NOT NULL DEFAULT 0,
        icon TEXT NOT NULL,
        color TEXT NOT NULL,
        is_shared INTEGER NOT NULL DEFAULT 1,
        is_archived INTEGER NOT NULL DEFAULT 0,
        archived_at TEXT,
        recurrence_resume_after TEXT,
        billing_cycle_start_day INTEGER,
        statement_due_day INTEGER,
        minimum_due REAL,
        minimum_due_minor INTEGER,
        limit_amount REAL,
        limit_amount_minor INTEGER,
        display_order INTEGER,
        billing_configuration TEXT,
        created_at TEXT NOT NULL
      )
    ''',
  r'''
      CREATE TABLE category (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        icon TEXT NOT NULL,
        color TEXT NOT NULL,
        is_default INTEGER NOT NULL DEFAULT 0,
        type TEXT NOT NULL DEFAULT 'both',
        parent_id INTEGER,
        spending_limit REAL,
        spending_limit_minor INTEGER,
        dark_color TEXT,
        is_archived INTEGER NOT NULL DEFAULT 0,
        is_system INTEGER NOT NULL DEFAULT 0
      )
    ''',
  r'''
      CREATE TABLE transaction_log (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        account_id INTEGER NOT NULL,
        category_id INTEGER NOT NULL,
        title TEXT NOT NULL,
        amount REAL NOT NULL,
        amount_minor INTEGER NOT NULL DEFAULT 0,
        type TEXT NOT NULL,
        date TEXT NOT NULL,
        note TEXT,
        recurrence TEXT NOT NULL DEFAULT 'none',
        recurrence_end_date TEXT,
        is_private INTEGER NOT NULL DEFAULT 0,
        tags TEXT NOT NULL DEFAULT '',
        parent_id INTEGER,
        transfer_to_account_id INTEGER,
        created_at TEXT NOT NULL,
        subcategory_id INTEGER,
        is_budget_included INTEGER NOT NULL DEFAULT 1,
        recurrence_template_id INTEGER,
        recurrence_scheduled_date TEXT,
        recurrence_resume_after TEXT,
        FOREIGN KEY (account_id) REFERENCES account (id),
        FOREIGN KEY (category_id) REFERENCES category (id),
        FOREIGN KEY (subcategory_id) REFERENCES category (id) ON DELETE SET NULL
      )
  ''',
  r'''CREATE UNIQUE INDEX IF NOT EXISTS transaction_recurrence_occurrence ON transaction_log(recurrence_template_id, recurrence_scheduled_date)''',
  r'''CREATE INDEX IF NOT EXISTS transaction_log_date ON transaction_log(date)''',
  r'''CREATE INDEX IF NOT EXISTS transaction_log_account ON transaction_log(account_id, date)''',
  r'''CREATE INDEX IF NOT EXISTS transaction_log_category ON transaction_log(category_id, date)''',
  r'''CREATE INDEX IF NOT EXISTS transaction_log_parent ON transaction_log(parent_id)''',
  r'''
      CREATE TABLE budget (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        category_id INTEGER NOT NULL,
        month TEXT NOT NULL,
        limit_amount REAL NOT NULL,
        limit_amount_minor INTEGER NOT NULL DEFAULT 0,
        recurrence TEXT NOT NULL DEFAULT 'monthly',
        group_name TEXT,
        FOREIGN KEY (category_id) REFERENCES category (id) ON DELETE CASCADE
      )
    ''',
  r'''
      CREATE TABLE partner_snapshot (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        partner_name TEXT NOT NULL,
        partner_display_color TEXT NOT NULL,
        encoded_data TEXT NOT NULL,
        imported_at TEXT NOT NULL,
        partner_key TEXT NOT NULL DEFAULT ''
      )
    ''',
  r'''
      CREATE TABLE savings_goal (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        target_amount REAL NOT NULL,
        target_amount_minor INTEGER NOT NULL DEFAULT 0,
        current_amount REAL NOT NULL DEFAULT 0.0,
        current_amount_minor INTEGER NOT NULL DEFAULT 0,
        target_date TEXT,
        color TEXT NOT NULL,
        icon TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''',
  r'''
      CREATE TABLE debt_loan (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        type TEXT NOT NULL,
        balance REAL NOT NULL,
        balance_minor INTEGER NOT NULL DEFAULT 0,
        original_amount REAL NOT NULL,
        original_amount_minor INTEGER NOT NULL DEFAULT 0,
        interest_rate REAL NOT NULL,
        monthly_payment REAL NOT NULL,
        monthly_payment_minor INTEGER NOT NULL DEFAULT 0,
        start_date TEXT NOT NULL,
        created_at TEXT NOT NULL,
        linked_account_id INTEGER
      )
    ''',
  r'''
      CREATE TABLE filter_preset (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        filters_json TEXT NOT NULL
      )
    ''',
  r'''
      CREATE TABLE transaction_template (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        amount REAL NOT NULL,
        amount_minor INTEGER NOT NULL DEFAULT 0,
        type TEXT NOT NULL,
        category_id INTEGER NOT NULL,
        account_id INTEGER NOT NULL,
        FOREIGN KEY (account_id) REFERENCES account (id) ON DELETE CASCADE,
        FOREIGN KEY (category_id) REFERENCES category (id)
      )
  ''',
  r'''
      CREATE TABLE health_score_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        date TEXT NOT NULL,
        score REAL NOT NULL
      )
    ''',
  r'''
      CREATE TABLE sync_queue (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        action TEXT NOT NULL,
        table_name TEXT NOT NULL,
        record_id INTEGER NOT NULL,
        record_data TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''',
  r'''
      CREATE TABLE diagnostic_profile (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_profile_id INTEGER NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        current_act INTEGER NOT NULL DEFAULT 0,
        current_section INTEGER NOT NULL DEFAULT 0,
        completed INTEGER NOT NULL DEFAULT 0,
        profile_json TEXT NOT NULL
      )
    ''',
  r'''
      CREATE TABLE intelligence_report_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        month TEXT NOT NULL UNIQUE,
        report_json TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''',
  r'''
      CREATE TABLE weekly_checkins (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        week_end_date TEXT NOT NULL UNIQUE,
        mood TEXT NOT NULL,
        reason_tags TEXT,
        notes TEXT,
        created_at TEXT NOT NULL
      )
    ''',
  r'''
      CREATE TABLE planning_meta (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        month TEXT NOT NULL UNIQUE,
        estimated_income REAL NOT NULL,
        estimated_income_minor INTEGER NOT NULL DEFAULT 0,
        strategy TEXT NOT NULL,
        needs_pct REAL NOT NULL,
        wants_pct REAL NOT NULL,
        savings_pct REAL NOT NULL,
        investments_pct REAL NOT NULL,
        emergency_pct REAL NOT NULL,
        is_completed INTEGER NOT NULL DEFAULT 1,
        updated_at TEXT NOT NULL
      )
    ''',
  r'''
      CREATE TABLE report_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        report_type TEXT NOT NULL,
        reporting_month TEXT NOT NULL,
        generated_at TEXT NOT NULL,
        file_path TEXT NOT NULL,
        file_size_bytes INTEGER NOT NULL,
        checksum TEXT NOT NULL,
        is_auto_generated INTEGER NOT NULL DEFAULT 1
      )
    ''',
  r'''CREATE TABLE IF NOT EXISTS monthly_report_catalog (
        profile_id INTEGER NOT NULL,
        reporting_month TEXT NOT NULL,
        assets_json TEXT NOT NULL,
        PRIMARY KEY (profile_id, reporting_month)
      )''',
  r'''
      CREATE TABLE backup_metadata (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''',
  r'''
      CREATE TABLE balance_audit_log (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        account_id INTEGER NOT NULL,
        timestamp TEXT NOT NULL,
        event_type TEXT NOT NULL,
        opening_balance_minor INTEGER NOT NULL,
        net_transactions_minor INTEGER NOT NULL,
        calculated_balance_minor INTEGER NOT NULL,
        stored_balance_minor INTEGER NOT NULL,
        reconciliation_status TEXT NOT NULL
      )
    ''',
];
