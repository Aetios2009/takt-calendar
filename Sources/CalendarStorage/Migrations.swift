import Foundation
import GRDB

public enum CalendarMigrations {
    public static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()

        migrator.registerMigration("v1_initial") { db in
            try db.create(table: "accounts") { t in
                t.column("id", .text).primaryKey()
                t.column("provider", .text).notNull()
                t.column("display_name", .text).notNull()
                t.column("email_or_handle", .text)
                t.column("is_enabled", .integer).notNull().defaults(to: 1)
                t.column("created_at", .double).notNull()
            }

            try db.create(table: "calendars") { t in
                t.column("id", .text).primaryKey()
                t.column("account_id", .text).notNull()
                    .references("accounts", onDelete: .cascade)
                t.column("remote_id", .text).notNull()
                t.column("title", .text).notNull()
                t.column("color_hex", .text).notNull()
                t.column("is_visible", .integer).notNull().defaults(to: 1)
                t.column("is_read_only", .integer).notNull().defaults(to: 0)
                t.column("is_primary", .integer).notNull().defaults(to: 0)
                t.column("sync_token", .text)
            }

            try db.create(table: "events") { t in
                t.column("id", .text).primaryKey()
                t.column("calendar_id", .text).notNull()
                    .references("calendars", onDelete: .cascade)
                t.column("remote_id", .text)
                t.column("ical_uid", .text)
                t.column("title", .text).notNull()
                t.column("notes", .text)
                t.column("location", .text)
                t.column("meeting_url", .text)
                t.column("start_timestamp", .double).notNull()
                t.column("end_timestamp", .double).notNull()
                t.column("timezone_id", .text).notNull()
                t.column("is_all_day", .integer).notNull().defaults(to: 0)
                t.column("rrule", .text)
                t.column("recurrence_end_timestamp", .double)
                t.column("exdates_json", .text)
                t.column("recurring_master_id", .text)
                t.column("status", .text).notNull().defaults(to: "confirmed")
                t.column("event_type", .text).notNull().defaults(to: "default")
                t.column("etag", .text)
                t.column("updated_at", .double).notNull()
                t.column("is_dirty", .integer).notNull().defaults(to: 0)
            }

            try db.create(table: "notion_links") { t in
                t.column("event_id", .text).notNull()
                    .references("events", onDelete: .cascade)
                t.column("notion_page_id", .text).notNull()
                t.column("notion_url", .text).notNull()
                t.column("page_title", .text)
                t.column("cached_at", .double).notNull()
            }

            try db.create(table: "pending_mutations") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("account_id", .text).notNull()
                t.column("entity_type", .text).notNull()
                t.column("entity_id", .text).notNull()
                t.column("operation", .text).notNull()
                t.column("payload_json", .text).notNull()
                t.column("retry_count", .integer).notNull().defaults(to: 0)
                t.column("created_at", .double).notNull()
            }

            try db.execute(sql: """
                CREATE INDEX idx_events_range
                ON events(calendar_id, start_timestamp, end_timestamp)
            """)

            try db.execute(sql: """
                CREATE INDEX idx_events_recurring
                ON events(calendar_id, rrule, recurrence_end_timestamp)
                WHERE rrule IS NOT NULL
            """)

            try db.execute(sql: """
                CREATE INDEX idx_events_remote
                ON events(calendar_id, remote_id)
            """)
        }

        migrator.registerMigration("v2_fts") { db in
            try db.execute(sql: """
                CREATE VIRTUAL TABLE events_fts USING fts5(
                    title,
                    location,
                    notes,
                    content='events',
                    content_rowid='rowid'
                )
            """)

            try db.execute(sql: """
                CREATE TRIGGER events_ai AFTER INSERT ON events BEGIN
                    INSERT INTO events_fts(rowid, title, location, notes)
                    VALUES (new.rowid, new.title, new.location, new.notes);
                END
            """)

            try db.execute(sql: """
                CREATE TRIGGER events_ad AFTER DELETE ON events BEGIN
                    INSERT INTO events_fts(events_fts, rowid, title, location, notes)
                    VALUES ('delete', old.rowid, old.title, old.location, old.notes);
                END
            """)

            try db.execute(sql: """
                CREATE TRIGGER events_au AFTER UPDATE ON events BEGIN
                    INSERT INTO events_fts(events_fts, rowid, title, location, notes)
                    VALUES ('delete', old.rowid, old.title, old.location, old.notes);
                    INSERT INTO events_fts(rowid, title, location, notes)
                    VALUES (new.rowid, new.title, new.location, new.notes);
                END
            """)
        }

        return migrator
    }
}
