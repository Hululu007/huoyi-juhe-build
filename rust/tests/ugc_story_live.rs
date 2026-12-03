//! 番茄短故事（UGC）信息流真站冒烟：feed 首屏 + 游标续页。
//!
//! 默认不跑（`#[ignore]`），只在联调时显式触发：
//!
//! ```text
//! cargo test --manifest-path rust/Cargo.toml --test ugc_story_live -- --ignored --nocapture --test-threads=1
//! ```
//!
//! 验官方 `/reading/ugc/feed/cell_data/v` 真回包形态与壳侧契约对齐：
//! 首屏只带 offset（不带 session_id），回包 `data` 里要有
//! `cell_view.cell_data`、`next_offset`、`session_id`；第二页把
//! `next_offset` 与 `session_id` 原样带回，游标必须推进。

mod common;

use std::time::Instant;

use common::{build_server, pool_json, TempDir};
use fqapi_core::endpoints::Params;

fn pairs(items: &[(&str, &str)]) -> Params {
    Params::from_pairs(
        items
            .iter()
            .map(|(k, v)| (k.to_string(), v.to_string()))
            .collect(),
    )
}

fn cell_count(value: &serde_json::Value) -> usize {
    value
        .get("data")
        .and_then(|d| d.get("cell_view"))
        .and_then(|c| c.get("cell_data"))
        .and_then(|v| v.as_array())
        .map(|a| a.len())
        .unwrap_or(0)
}

#[tokio::test]
#[ignore = "hits the live fanqie upstream"]
async fn live_ugc_story_feed_two_pages() {
    let dir = TempDir::new("ugc-story-feed");
    let srv = build_server(&dir, None, &[], &[], &pool_json(1)).await;
    let feed = srv.handler("ugc_stories").expect("route ugc_stories");

    let t = Instant::now();
    let page1 = feed(&srv.ctx, &pairs(&[("offset", "0")]))
        .await
        .expect("ugc feed page 1 must succeed");
    let raw1 = serde_json::to_string(&page1).unwrap_or_default();
    std::fs::write("/tmp/ugc_story_page1.json", &raw1).ok();
    println!(
        "ugc page1 ok in {:?}: len={} cells={}",
        t.elapsed(),
        raw1.len(),
        cell_count(&page1)
    );
    assert!(cell_count(&page1) > 0, "page 1 must carry story cells");

    let data = page1.get("data").expect("page 1 data");
    let next_offset = data
        .get("next_offset")
        .and_then(|v| v.as_i64())
        .expect("page 1 next_offset");
    let session_id = data
        .get("session_id")
        .and_then(|v| v.as_str())
        .unwrap_or_default()
        .to_string();
    println!("page1 cursor: next_offset={next_offset} session_id={session_id}");
    assert!(next_offset > 0, "cursor must advance past the first page");

    let t = Instant::now();
    let page2 = feed(
        &srv.ctx,
        &pairs(&[
            ("offset", &next_offset.to_string()),
            ("session_id", &session_id),
        ]),
    )
    .await
    .expect("ugc feed page 2 must succeed");
    println!(
        "ugc page2 ok in {:?}: cells={}",
        t.elapsed(),
        cell_count(&page2)
    );
    assert!(cell_count(&page2) > 0, "page 2 must carry story cells");
}
