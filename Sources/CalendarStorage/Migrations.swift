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

        migrator.registerMigration("v3_google_and_invites") { db in
            try db.alter(table: "accounts") { t in
                t.add(column: "avatar_url", .text)
                t.add(column: "oauth_client_id", .text)
            }

            try db.alter(table: "calendars") { t in
                t.add(column: "color_id", .text)
                t.add(column: "access_role", .text).notNull().defaults(to: "owner")
            }

            try db.alter(table: "events") { t in
                t.add(column: "organizer_email", .text)
                t.add(column: "organizer_name", .text)
                t.add(column: "is_organizer", .integer).notNull().defaults(to: 1)
                t.add(column: "guests_can_modify", .integer).notNull().defaults(to: 0)
                t.add(column: "guests_can_invite_others", .integer).notNull().defaults(to: 1)
                t.add(column: "guests_can_see_other_guests", .integer).notNull().defaults(to: 1)
                t.add(column: "transparency", .text).notNull().defaults(to: "opaque")
                t.add(column: "visibility", .text).notNull().defaults(to: "default")
                t.add(column: "color_id", .text)
                t.add(column: "conference_json", .text)
                t.add(column: "reminders_json", .text)
                t.add(column: "recurrence_id", .double)
            }

            try db.create(table: "event_attendees") { t in
                t.column("event_id", .text).notNull()
                    .references("events", onDelete: .cascade)
                t.column("email", .text).notNull()
                t.column("display_name", .text)
                t.column("response_status", .text).notNull().defaults(to: "needsAction")
                t.column("is_optional", .integer).notNull().defaults(to: 0)
                t.column("is_organizer", .integer).notNull().defaults(to: 0)
                t.column("is_self", .integer).notNull().defaults(to: 0)
                t.column("comment", .text)
                t.primaryKey(["event_id", "email"])
            }

            try db.create(table: "recent_attendees") { t in
                t.column("email", .text).primaryKey()
                t.column("display_name", .text)
                t.column("last_seen_at", .double).notNull()
                t.column("use_count", .integer).notNull().defaults(to: 1)
            }

            try db.execute(sql: """
                CREATE INDEX idx_events_master
                ON events(calendar_id, recurring_master_id)
                WHERE recurring_master_id IS NOT NULL
            """)
        }

        migrator.registerMigration("v4_performance_indexes") { db in
            // Deduplicate any legacy `(calendar_id, remote_id)` collisions before creating
            // the partial unique index, keeping the highest-priority row (dirty, newest, last inserted).
            let duplicatePairs = try Row.fetchAll(
                db,
                sql: """
                    SELECT loser.id AS loser_id, winner.id AS winner_id
                    FROM events AS loser
                    JOIN events AS winner
                      ON winner.calendar_id = loser.calendar_id
                     AND winner.remote_id = loser.remote_id
                     AND winner.id != loser.id
                    WHERE loser.remote_id IS NOT NULL
                      AND loser.remote_id != ''
                      AND NOT EXISTS (
                          SELECT 1 FROM events AS better
                          WHERE better.calendar_id = winner.calendar_id
                            AND better.remote_id = winner.remote_id
                            AND (
                                better.is_dirty > winner.is_dirty
                                OR (better.is_dirty = winner.is_dirty AND better.updated_at > winner.updated_at)
                                OR (better.is_dirty = winner.is_dirty
                                    AND better.updated_at = winner.updated_at
                                    AND better.rowid > winner.rowid)
                            )
                      )
                """
            )

            for pair in duplicatePairs {
                let loserID: String = pair["loser_id"]
                let winnerID: String = pair["winner_id"]
                try db.execute(
                    sql: "UPDATE events SET recurring_master_id = ? WHERE recurring_master_id = ?",
                    arguments: [winnerID, loserID]
                )
                try db.execute(
                    sql: """
                        INSERT OR IGNORE INTO event_attendees (
                            event_id, email, display_name, response_status,
                            is_optional, is_organizer, is_self, comment
                        )
                        SELECT ?, email, display_name, response_status,
                               is_optional, is_organizer, is_self, comment
                        FROM event_attendees
                        WHERE event_id = ?
                    """,
                    arguments: [winnerID, loserID]
                )
                try db.execute(
                    sql: "DELETE FROM event_attendees WHERE event_id = ?",
                    arguments: [loserID]
                )
                try db.execute(
                    sql: "UPDATE notion_links SET event_id = ? WHERE event_id = ?",
                    arguments: [winnerID, loserID]
                )
                try db.execute(
                    sql: "UPDATE pending_mutations SET entity_id = ? WHERE entity_type = 'event' AND entity_id = ?",
                    arguments: [winnerID, loserID]
                )
                try db.execute(
                    sql: "DELETE FROM events WHERE id = ?",
                    arguments: [loserID]
                )
            }

            try db.execute(sql: """
                CREATE UNIQUE INDEX IF NOT EXISTS idx_events_calendar_remote_unique
                ON events(calendar_id, remote_id)
                WHERE remote_id IS NOT NULL AND remote_id != ''
            """)

            try db.execute(sql: """
                CREATE INDEX IF NOT EXISTS idx_calendars_account
                ON calendars(account_id)
            """)

            try db.execute(sql: """
                CREATE INDEX IF NOT EXISTS idx_events_ical_uid
                ON events(ical_uid)
                WHERE ical_uid IS NOT NULL
            """)

            try db.execute(sql: """
                CREATE INDEX IF NOT EXISTS idx_events_recurring_master_id
                ON events(recurring_master_id)
                WHERE recurring_master_id IS NOT NULL
            """)

            try db.execute(sql: """
                CREATE INDEX IF NOT EXISTS idx_events_recurring_end
                ON events(calendar_id, recurrence_end_timestamp, start_timestamp)
                WHERE rrule IS NOT NULL
            """)

            try db.execute(sql: """
                CREATE INDEX IF NOT EXISTS idx_events_start_end
                ON events(start_timestamp, end_timestamp)
            """)

            try db.execute(sql: """
                CREATE INDEX IF NOT EXISTS idx_notion_links_event
                ON notion_links(event_id)
            """)

            try db.execute(sql: """
                CREATE INDEX IF NOT EXISTS idx_pending_mutations_account_created
                ON pending_mutations(account_id, created_at, id)
            """)

            try db.execute(sql: """
                CREATE INDEX IF NOT EXISTS idx_pending_mutations_entity_id
                ON pending_mutations(entity_id)
            """)
        }

        return migrator
    }
}
