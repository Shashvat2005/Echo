// Links the same discovery routine as echo_core.dll, without Dart or SQLite.
fn main() -> anyhow::Result<()> {
    let root = std::env::args().nth(1).expect("provide a fixture root");
    let result =
        echo_core::request(serde_json::json!({"cmd":"discover","options":{"roots":[root]}}))?;
    println!("{result}");
    Ok(())
}
