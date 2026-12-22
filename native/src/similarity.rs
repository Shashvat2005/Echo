use super::*;
use image::{DynamicImage, ImageDecoder, ImageReader, Limits, imageops::FilterType};
use rusqlite::{Connection, params};
use std::{collections::BTreeMap, io::BufReader};
#[cfg(target_os = "macos")]
fn heic(path: &str, stamp: &str) -> Result<(DynamicImage, u32, u32)> {
    use std::io::Read;
    unsafe extern "C" {
        fn echo_heic(
            input: *const u8,
            length: usize,
            pixels: *mut u8,
            capacity: usize,
            dimensions: *mut u32,
        ) -> i32;
    }
    let mut data = vec![];
    files::checked(path, stamp)?
        .take((96 << 20) + 1)
        .read_to_end(&mut data)?;
    ensure!(data.len() <= 96 << 20, "HEIC exceeds decode budget");
    let mut rgba = vec![0u8; 1024 * 1024 * 4];
    let mut dims = [0u32; 4];
    // Both buffers outlive this call and ImageIO receives their exact lengths.
    let ok = unsafe {
        echo_heic(
            data.as_ptr(),
            data.len(),
            rgba.as_mut_ptr(),
            rgba.len(),
            dims.as_mut_ptr(),
        )
    };
    ensure!(ok == 1, "Cannot decode HEIC");
    rgba.truncate(dims[0] as usize * dims[1] as usize * 4);
    let img = image::RgbaImage::from_raw(dims[0], dims[1], rgba)
        .ok_or_else(|| anyhow::anyhow!("Invalid thumbnail dimensions"))?;
    Ok((DynamicImage::ImageRgba8(img), dims[2], dims[3]))
}
fn decode(path: &str, stamp: &str) -> Result<(DynamicImage, u32, u32)> {
    #[cfg(target_os = "macos")]
    if path.to_lowercase().ends_with(".heic") || path.to_lowercase().ends_with(".heif") {
        return heic(path, stamp);
    }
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
    let (w, h) = (img.width(), img.height());
    Ok((img, w, h))
}
fn fingerprint(path: &str, stamp: &str) -> Result<(i64, u32, u32, Vec<u8>)> {
    let (img, w, h) = decode(path, stamp)?;
    let sample = img.resize_exact(9, 8, FilterType::Triangle);
    let tones = sample
        .resize_exact(4, 4, FilterType::Triangle)
        .into_rgb8()
        .into_raw();
    let pixels = sample.to_luma8();
    let mut bits = 0u64;
    for y in 0..8 {
        for x in 0..8 {
            bits = bits << 1 | u64::from(pixels[(x, y)][0] > pixels[(x + 1, y)][0]);
        }
    }
    ensure!(files::inspect(path)?.stamp == stamp, "Image changed");
    Ok((bits as i64, w, h, tones))
}
struct Sample {
    id: i64,
    root: String,
    hash: Option<String>,
    tones: Vec<u8>,
}
struct Node {
    fp: i64,
    examples: Vec<Sample>,
    edges: BTreeMap<u32, usize>,
}
pub fn index(db: &mut Connection, id: i64, threshold: u32, scope: &str) -> Result<()> {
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
        let batch = db
            .prepare_cached(
                "SELECT f.id,f.path,f.stamp,f.fp,f.root,f.hash,t.tones
            FROM files f LEFT JOIN image_tones t ON t.path=f.path AND t.stamp=f.stamp
            WHERE f.scan=? AND f.category='Images' AND f.id>? ORDER BY f.id LIMIT 64",
            )?
            .query_map(params![id, cursor], |r| {
                Ok((
                    r.get::<_, i64>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, String>(2)?,
                    r.get::<_, Option<i64>>(3)?,
                    r.get::<_, String>(4)?,
                    r.get::<_, Option<String>>(5)?,
                    r.get::<_, Option<Vec<u8>>>(6)?,
                ))
            })?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        if batch.is_empty() {
            break;
        }
        let tx = db.transaction()?;
        for (key, path, stamp, cached, root, hash, stored) in batch {
            check()?;
            cursor = key;
            progress().done += 1;
            progress().path = path.clone();
            let (fp, tones) = if let (Some(fp), Some(t)) = (cached, stored)
                && t.len() == 48
            {
                (fp, t)
            } else {
                match fingerprint(&path, &stamp) {
                    Ok((fp, w, h, tones)) => {
                        tx.execute(
                            "INSERT OR REPLACE INTO image_tones VALUES(?,?,?)",
                            params![path, stamp, tones],
                        )?;
                        tx.execute(
                            "UPDATE files SET fp=?,width=?,height=? WHERE id=?",
                            params![fp, w, h, key],
                        )?;
                        (fp, tones)
                    }
                    Err(e) => {
                        scan::issue(&tx, id, &path, &e.to_string())?;
                        continue;
                    }
                }
            };
            let sample = Sample {
                id: key,
                root,
                hash,
                tones,
            };
            if !tree.is_empty() {
                let mut todo = vec![0usize];
                let mut best = None;
                let mut bound = threshold;
                while let Some(i) = todo.pop() {
                    let n = &tree[i];
                    let d = (fp ^ n.fp).count_ones();
                    if d <= bound {
                        for other in &n.examples {
                            if !scan::related(
                                scope,
                                &sample.root,
                                sample.hash.as_deref(),
                                &other.root,
                                other.hash.as_deref(),
                            ) {
                                continue;
                            }
                            // dHash alone maps every flat color to the same word.
                            let delta: u32 = sample
                                .tones
                                .iter()
                                .zip(&other.tones)
                                .map(|(a, b)| u32::from(a.abs_diff(*b)))
                                .sum();
                            if delta <= 48 * 64
                                && best
                                    .is_none_or(|(distance, diff, _)| (d, delta) < (distance, diff))
                            {
                                best = Some((d, delta, other.id));
                                bound = d;
                            }
                        }
                        if bound == 0 && best.is_some() {
                            break;
                        }
                    }
                    todo.extend(
                        n.edges
                            .range(d.saturating_sub(bound)..=d + bound)
                            .map(|(_, j)| *j),
                    );
                }
                if let Some((d, _, other)) = best {
                    tx.execute(
                        "INSERT INTO similar VALUES(?,?,?,?)",
                        params![id, other, key, d],
                    )?;
                }
                let mut i = 0;
                loop {
                    let d = (fp ^ tree[i].fp).count_ones();
                    if d == 0 {
                        let examples = &mut tree[i].examples;
                        if !examples.iter().any(|e| {
                            e.root == sample.root && e.hash.is_some() && e.hash == sample.hash
                        }) {
                            if examples.len() == 16 {
                                examples.remove(0);
                            }
                            examples.push(sample);
                        }
                        break;
                    }
                    if let Some(&next) = tree[i].edges.get(&d) {
                        i = next
                    } else {
                        let j = tree.len();
                        tree[i].edges.insert(d, j);
                        tree.push(Node {
                            fp,
                            examples: vec![sample],
                            edges: BTreeMap::new(),
                        });
                        break;
                    }
                }
            } else {
                tree.push(Node {
                    fp,
                    examples: vec![sample],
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

fn metadata(input: std::fs::File) -> Vec<String> {
    use exif::{In, Reader, Tag};
    use std::io::Read;
    let mut data = vec![];
    if input.take(8 << 20).read_to_end(&mut data).is_err() {
        return vec![];
    }
    let Ok(exif) = Reader::new().read_from_container(&mut std::io::Cursor::new(data)) else {
        return vec![];
    };
    [
        (Tag::Model, "Camera"),
        (Tag::DateTimeOriginal, "Taken"),
        (Tag::FNumber, "Aperture"),
        (Tag::ExposureTime, "Exposure"),
        (Tag::FocalLength, "Focal length"),
        (Tag::PhotographicSensitivity, "ISO"),
    ]
    .into_iter()
    .filter_map(|(tag, name)| {
        let f = exif.get_field(tag, In::PRIMARY)?;
        let value = f
            .display_value()
            .with_unit(&exif)
            .to_string()
            .chars()
            .filter(|c| !c.is_control())
            .take(100)
            .collect::<String>();
        Some(format!("{name}  {value}"))
    })
    .collect()
}
// Normalize both images to the same dimensions. Laplacian RMS is an
// edge-contrast hint only. Noise and sharpening can raise the value too.
fn edge_contrast(image: &DynamicImage) -> f64 {
    let sample = image
        .resize_exact(160, 160, FilterType::Triangle)
        .to_luma8();
    let luma = |x, y| i32::from(sample[(x, y)][0]);
    let mut sum = 0i64;
    for y in 1..159u32 {
        for x in 1..159u32 {
            let lap =
                4 * luma(x, y) - luma(x - 1, y) - luma(x + 1, y) - luma(x, y - 1) - luma(x, y + 1);
            sum += i64::from(lap * lap);
        }
    }
    (sum as f64 / (158.0 * 158.0)).sqrt()
}

pub fn preview(db: &Connection, id: i64) -> Result<Value> {
    use base64::{Engine, engine::general_purpose::STANDARD};
    use std::io::{Cursor, Read};
    let (path, stamp): (String, String) =
        db.query_row("SELECT path,stamp FROM files WHERE id=?", [id], |r| {
            Ok((r.get(0)?, r.get(1)?))
        })?;
    let file = files::checked(&path, &stamp)?;
    let category = files::category(&path);
    if matches!(category, "Music" | "Videos") {
        return media::preview(&path, &stamp, category == "Videos");
    }
    if category == "Images" {
        let (img, w, h) = decode(&path, &stamp)?;
        let mut cursor = Cursor::new(Vec::new());
        let thumbnail = img.thumbnail(1024, 1024);
        let edges = edge_contrast(&thumbnail);
        let sample = thumbnail
            .resize_exact(160, 160, FilterType::Triangle)
            .into_luma8();
        let dark = sample.as_raw().iter().filter(|&&y| y <= 4).count() as f64 / 256.;
        let light = sample.as_raw().iter().filter(|&&y| y >= 251).count() as f64 / 256.;
        thumbnail.write_to(&mut cursor, image::ImageFormat::Png)?;
        let details = metadata(file);
        ensure!(
            files::inspect(&path)?.stamp == stamp,
            "Image changed during preview"
        );
        return Ok(
            json!({"image":STANDARD.encode(cursor.into_inner()),"width":w,"height":h,"exif":details,"edges":edges,"nearBlack":dark,"nearWhite":light}),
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
