// App-open schedules reference a saved scan profile. No operation or path is
// accepted from timer callbacks, and missed intervals coalesce into one run.
use super::*;
use rusqlite::{Connection, OptionalExtension, params};

pub fn settings(db: &Connection, requested: &Value, now: i64) -> Result<Value> {
    if requested.is_null() {
        return Ok(Value::Null);
    }
    let profile = string(requested, "profile")?;
    let hours = requested["hours"].as_i64().unwrap_or_default();
    ensure!(matches!(hours, 1 | 24 | 168), "Unsupported scan interval");
    let stored: String = db.query_row(
        "SELECT options FROM profiles WHERE name=?",
        [profile],
        |r| r.get(0),
    )?;
    let o: scan::Options = serde_json::from_str(&stored)?;
    ensure!(
        !o.roots.is_empty(),
        "Save a profile with at least one folder"
    );
    Ok(json!({"profile":profile,"hours":hours,"next":now+hours*3600}))
}
pub fn tick(db: &mut Connection, now: i64) -> Result<Value> {
    let value: Option<String> = db
        .query_row(
            "SELECT value FROM preferences WHERE name='schedule'",
            [],
            |r| r.get(0),
        )
        .optional()?;
    let Some(raw) = value else {
        return Ok(json!({}));
    };
    let schedule: Value = serde_json::from_str(&raw)?;
    if schedule.is_null() || schedule["next"].as_i64().is_none_or(|due| due > now) {
        return Ok(json!({}));
    }
    let updated = settings(db, &schedule, now)?;
    let stored: String = db.query_row(
        "SELECT options FROM profiles WHERE name=?",
        [string(&schedule, "profile")?],
        |r| r.get(0),
    )?;
    let changed = db.execute(
        "UPDATE preferences SET value=? WHERE name='schedule' AND value=?",
        params![updated.to_string(), raw],
    )?;
    ensure!(changed == 1, "Schedule changed");
    scan::run(db, serde_json::from_str(&stored)?)
}
pub fn now() -> Result<i64> {
    Ok(std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)?
        .as_secs() as i64)
}
