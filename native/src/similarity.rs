use super::*;
use image::{DynamicImage, ImageDecoder, ImageReader, Limits, imageops::FilterType};
use rusqlite::{Connection, params};
use std::{collections::BTreeMap, io::BufReader};
fn decode(path: &str, stamp: &str) -> Result<DynamicImage> {
    let mut reader =
        ImageReader::new(BufReader::new(files::checked(path, stamp)?)).with_guessed_format()?;
    let mut limits = Limits::default();
    limits.max_alloc = Some(192 << 20);
    reader.limits(limits);
    let mut decoder = reader.into_decoder()?;
    ensure!(
        decoder.total_bytes() <= 192 << 20,
        "Image exceeds decode budget"
    );
    let orientation = decoder.orientation()?;
    let mut img = DynamicImage::from_decoder(decoder)?;
    img.apply_orientation(orientation);
    Ok(img)
}
fn fingerprint(path: &str, stamp: &str) -> Result<(i64, u32, u32)> {
    let img = decode(path, stamp)?;
    let pixels = img.resize_exact(9, 8, FilterType::Triangle).to_luma8();
    let mut bits = 0u64;
    for y in 0..8 {
        for x in 0..8 {
            bits = bits << 1 | u64::from(pixels[(x, y)][0] > pixels[(x + 1, y)][0]);
        }
    }
    ensure!(files::inspect(path)?.stamp == stamp, "Image changed");
    Ok((bits as i64, img.width(), img.height()))
}
struct Node {
    fp: i64,
    id: i64,
    edges: BTreeMap<u32, usize>,
}
pub fn index(db: &mut Connection, id: i64, threshold: u32) -> Result<()> {
    let count = db.query_row(
        "SELECT count(*) FROM files WHERE scan=? AND category='Images'",
        [id],
        |r| r.get::<_, i64>(0).map(|v| v as u64),
    )?;
    stage("Comparing photographs", count);
    // A BK-tree indexes distinct fingerprints. Store one nearest earlier neighbor per file.
    let mut tree: Vec<Node> = Vec::new();
    let mut cursor = 0i64;
    loop {
        let batch=db.prepare_cached("SELECT id,path,stamp,fp FROM files WHERE scan=? AND category='Images' AND id>? ORDER BY id LIMIT 64")?.query_map(params![id,cursor],|r|Ok((r.get::<_,i64>(0)?,r.get::<_,String>(1)?,r.get::<_,String>(2)?,r.get::<_,Option<i64>>(3)?)))?.collect::<rusqlite::Result<Vec<_>>>()?;
        if batch.is_empty() {
            break;
        }
        let tx = db.transaction()?;
        for (key, path, stamp, cached) in batch {
            check()?;
            cursor = key;
            progress().done += 1;
            progress().path = path.clone();
            let fp = if let Some(fp) = cached {
                fp
            } else {
                match fingerprint(&path, &stamp) {
                    Ok((fp, w, h)) => {
                        tx.execute(
                            "UPDATE files SET fp=?,width=?,height=? WHERE id=?",
                            params![fp, w, h, key],
                        )?;
                        fp
                    }
                    Err(e) => {
                        scan::issue(&tx, id, &path, &e.to_string())?;
                        continue;
                    }
                }
            };
            if !tree.is_empty() {
                let mut todo = vec![0usize];
                let mut best = None;
                let mut bound = threshold;
                while let Some(i) = todo.pop() {
                    let n = &tree[i];
                    let d = (fp ^ n.fp).count_ones();
                    if d <= bound {
                        best = Some((n.id, d));
                        bound = d;
                        if d == 0 {
                            break;
                        }
                    }
                    todo.extend(
                        n.edges
                            .range(d.saturating_sub(bound)..=d + bound)
                            .map(|(_, j)| *j),
                    );
                }
                if let Some((other, d)) = best {
                    tx.execute("INSERT INTO similar SELECT ?,?,?,? WHERE NOT EXISTS(SELECT 1 FROM files a JOIN files b ON a.hash=b.hash WHERE a.id=? AND b.id=?)",params![id,other,key,d,other,key])?;
                }
                let mut i = 0;
                loop {
                    let d = (fp ^ tree[i].fp).count_ones();
                    if d == 0 {
                        break;
                    }
                    if let Some(&next) = tree[i].edges.get(&d) {
                        i = next
                    } else {
                        let j = tree.len();
                        tree[i].edges.insert(d, j);
                        tree.push(Node {
                            fp,
                            id: key,
                            edges: BTreeMap::new(),
                        });
                        break;
                    }
                }
            } else {
                tree.push(Node {
                    fp,
                    id: key,
                    edges: BTreeMap::new(),
                })
            }
        }
        tx.commit()?;
    }
    Ok(())
}
pub fn list(db: &Connection, id: i64, q: &Value) -> Result<Value> {
    let mut rows = store::collect(
        db,
        "SELECT a,b,distance FROM similar WHERE scan=? ORDER BY distance,rowid LIMIT 30 OFFSET ?",
        params![id, q["offset"].as_i64().unwrap_or_default()],
        |r| {
            Ok(json!({"a":r.get::<_,i64>(0)?,"b":r.get::<_,i64>(1)?,"distance":r.get::<_,u32>(2)?}))
        },
    )?;
    for pair in &mut rows {
        for k in ["a", "b"] {
            pair[k] = db.query_row(
                &format!("SELECT {} FROM files WHERE id=?", store::FIELDS),
                [pair[k].as_i64()],
                store::file_json,
            )?;
        }
    }
    Ok(json!({"rows":rows}))
}

pub fn preview(db: &Connection, id: i64) -> Result<Value> {
    use base64::{Engine, engine::general_purpose::STANDARD};
    use std::io::{Cursor, Read};
    let (path, stamp): (String, String) =
        db.query_row("SELECT path,stamp FROM files WHERE id=?", [id], |r| {
            Ok((r.get(0)?, r.get(1)?))
        })?;
    let file = files::checked(&path, &stamp)?;
    if files::category(&path) == "Images" {
        let img = decode(&path, &stamp)?;
        let mut cursor = Cursor::new(Vec::new());
        img.thumbnail(1024, 1024)
            .write_to(&mut cursor, image::ImageFormat::Png)?;
        return Ok(
            json!({"image":STANDARD.encode(cursor.into_inner()),"width":img.width(),"height":img.height()}),
        );
    }
    let mut bytes = vec![];
    file.take(4096).read_to_end(&mut bytes)?;
    if !bytes.contains(&0)
        && let Ok(s) = String::from_utf8(bytes)
    {
        return Ok(json!({"text":s}));
    }
    Ok(json!({}))
}
