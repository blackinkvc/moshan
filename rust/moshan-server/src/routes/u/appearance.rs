// SPDX-License-Identifier: MIT OR Apache-2.0
// 职责：外观（皮肤 + 强调色 + 壁纸）的读与 CSS 生成，逐条对齐 `moshan/appearance.py`。
// 不做：不挂路由（路由在 files.rs / pages.rs），不写默认值以外的配置。

#![allow(dead_code)]

use crate::jsonio;
use serde_json::{json, Value};
use std::path::{Path, PathBuf};

/// 九套皮肤：四套老皮肤 + 五套材质皮肤（机甲 / 岩石 / 深渊 / 吸血鬼 / 奇幻）。
/// 材质皮肤跟老四套一样只换 token —— 金属边、砂砾、虹彩是**客户端**画的
/// （原生自绘、网页版走 CSS 伪元素），服务端只负责色板，这样两端就不会走形。
pub const SKINS: [&str; 9] = [
    "classic", "g1", "g2", "g3", "mecha", "stone", "cthulhu", "vampire", "fantasy",
];
/// 默认强调色 = 石墨灰。
///
/// 以前是系统蓝 #0a84ff，而经典皮肤那边压根不吃强调色、一直显靛紫 #4f46e5，
/// 于是「默认是什么色」有三个答案。现在九套皮肤共用同一个色、默认统一成灰：
/// 不选的人得到一套中性界面，选了什么就一眼看见真的换了（2026-12-04 用户要求）。
pub const DEFAULT_ACCENT: &str = "#3b4252";
pub const BG_KEYS: [&str; 18] = [
    "dawn", "mist", "glass", "dusk", "moss", "graphite", // 原有六张
    "clay", "sakura", "olive", "ember", "linen", // 暖色五张（无蓝）
    "lilies", "bridge", "poppies", "sunrise", "haystack", "snow", // 莫奈六张
    "custom",
];
pub const SKIN_DEFAULT_BG: [(&str, &str); 9] = [
    ("classic", ""),
    ("g1", "dawn"),
    ("g2", "mist"),
    ("g3", "glass"),
    ("mecha", "sunrise"),   // 晨雾海港 + HUD，透明壳背后得有层次
    ("stone", ""),          // 哑光岩石不吃壁纸，压上一层就成塑料
    ("cthulhu", "lilies"),  // 深水睡莲，配深渊绿
    ("vampire", ""),        // 红黑丝绒压不住彩色的画
    ("fantasy", "bridge"),  // 幽绿拱桥，奇幻的「门」
];

const VEIL_LIGHT: &str = "linear-gradient(180deg, rgba(255,255,255,.24), \
rgba(255,255,255,.10) 52%, rgba(255,255,255,.18))";
const VEIL_DARK: &str = "linear-gradient(180deg, rgba(6,10,18,.40), \
rgba(6,10,18,.55))";

/// 三段皮肤的静态 CSS（`_skin_g1()+_skin_g2()+_skin_g3()` 的原文，编译期嵌入）。
const SKINS_CSS: &str = include_str!("assets/appearance_skins.css");

const WALL_HEAD: &str = r#"/* ===================== 背景 =====================
   强调色是全局一个值（九套皮肤天然共用）；背景反过来 ——
   auto 时各皮肤用自己的默认底，选了某一张则是九套共用那一张。 */
:root{--wall:none}
:root[data-theme="dark"]{--wall:none}
"#;

const CLASSIC_BODY: &str = r#":root[data-skin="classic"] body{
  background-image:var(--wall, none);
  background-color:var(--bg);
  background-size:cover;background-position:center;background-attachment:fixed;
}"#;

/// 强调色：**九套皮肤共用同一个**（含经典和五套材质皮肤）。
///
/// 这里以前排除 classic，材质皮肤那边又在自己的规则里把 `--pri` 钉死，
/// 结果「改强调色」只在 g1/g2/g3 上看得见 —— 用户选了石墨灰，界面还是靛紫。
/// 现在选择器只按深浅分两条、不再按皮肤排除：
///   · 特异性 `:root` + `:not([data-theme])` = (0,2,0)，与 `:root[data-skin="mecha"]`
///     同档，而这段 CSS 生成在皮肤规则**之后**，同档后者胜 —— 材质皮肤的主色
///     因此会被这里盖掉，`--pri2` 仍归皮肤自己（机甲的琥珀、吸血鬼的铜）。
const ACCENT_TPL: &str = r#"
/* ===================== 强调色（九套皮肤共用） ===================== */
:root:not([data-theme="dark"]){
  --pri:@@LIGHT@@;
  --pri-hi:color-mix(in srgb, var(--pri) 62%, #fff);
  --pri-solid:var(--pri);
  --pri-soft:color-mix(in srgb, var(--pri) 11%, var(--card));
  --pri-line:color-mix(in srgb, var(--pri) 30%, var(--card));
  --sh-pri:0 6px 18px -8px color-mix(in srgb, var(--pri) 55%, transparent);
}
:root[data-theme="dark"]{
  --pri:@@DARK@@;
  --pri-hi:color-mix(in srgb, var(--pri) 58%, #fff);
  --pri-solid:color-mix(in srgb, var(--pri) 82%, #000);
  --pri-soft:color-mix(in srgb, var(--pri) 22%, var(--card));
  --pri-line:color-mix(in srgb, var(--pri) 42%, var(--card));
  --sh-pri:0 6px 20px -8px color-mix(in srgb, var(--pri) 65%, transparent);
}
"#;

/// 毛玻璃四参数。以前是写死在皮肤里的常数，现在由用户调 ——
/// 原生端拿它去设 `NSVisualEffectView` + 噪声层，网页版拿它写 CSS 变量。
/// 默认值就是老「扁平毛玻璃」的手感，不动它不会发现跟以前有差别。
#[derive(Clone, Copy)]
pub struct Glass {
    pub alpha: f64, // 卡片底色不透明度 0.12–0.92
    pub blur: f64,  // 背景模糊 0–48
    pub grain: f64, // 颗粒 0–0.22
    pub sat: f64,   // 背景饱和 0.6–1.8
}

impl Default for Glass {
    fn default() -> Self {
        Glass { alpha: 0.58, blur: 18.0, grain: 0.06, sat: 1.15 }
    }
}

pub struct Settings {
    pub skin: String,
    pub accent: String,
    pub bg: String,
    pub glass: Glass,
}

fn root(cfg: &Value) -> PathBuf {
    if let Some(first) = cfg
        .get("allowed_roots")
        .and_then(|v| v.as_array())
        .and_then(|a| a.first())
        .and_then(|v| v.as_str())
    {
        return PathBuf::from(first);
    }
    let inbox = cfg.get("inbox_dir").and_then(|v| v.as_str()).unwrap_or(".");
    Path::new(inbox)
        .parent()
        .map(|p| p.to_path_buf())
        .unwrap_or_else(|| PathBuf::from("."))
}

pub fn folder(cfg: &Value) -> PathBuf {
    crate::paths::workbench_dir_for(cfg)
}

pub fn json_path(cfg: &Value) -> PathBuf {
    folder(cfg).join("appearance.json")
}

pub fn css_path(cfg: &Value) -> PathBuf {
    folder(cfg).join("appearance.css")
}

pub fn bg_path(cfg: &Value) -> PathBuf {
    folder(cfg).join("appearance-bg.jpg")
}

pub fn wall_dir(cfg: &Value) -> PathBuf {
    folder(cfg).join("wallpapers")
}

pub fn wall_path(cfg: &Value, key: &str) -> PathBuf {
    let k = key.trim();
    if !BG_KEYS.contains(&k) {
        return wall_dir(cfg).join("_none_.jpg");
    }
    wall_dir(cfg).join(format!("{k}.jpg"))
}

pub fn has_wall(cfg: &Value, key: &str) -> bool {
    wall_path(cfg, key).is_file()
}

pub fn wall_ver(cfg: &Value, key: &str) -> String {
    if key != "custom" {
        return String::new();
    }
    match std::fs::metadata(wall_path(cfg, key)).and_then(|m| m.modified()) {
        Ok(t) => match t.duration_since(std::time::UNIX_EPOCH) {
            Ok(d) => format!("?v={}", d.as_secs() as i64),
            Err(_) => String::new(),
        },
        Err(_) => String::new(),
    }
}

fn norm_hex(s: &str) -> String {
    let t = s.trim();
    let t = t.strip_prefix('#').unwrap_or(t);
    if t.len() == 6 && t.bytes().all(|b| b.is_ascii_hexdigit()) {
        format!("#{}", t.to_lowercase())
    } else {
        String::new()
    }
}

pub fn load(cfg: &Value) -> Settings {
    let mut out = Settings {
        skin: "classic".to_string(),
        accent: DEFAULT_ACCENT.to_string(),
        bg: "auto".to_string(),
        glass: Glass::default(),
    };
    let data = jsonio::read_json(&json_path(cfg)).unwrap_or(Value::Null);
    if let Some(d) = data.as_object() {
        let skin = d.get("skin").and_then(|v| v.as_str()).unwrap_or("").to_string();
        if SKINS.contains(&skin.as_str()) {
            out.skin = skin;
        }
        let accent = norm_hex(d.get("accent").and_then(|v| v.as_str()).unwrap_or(""));
        if !accent.is_empty() {
            out.accent = accent;
        }
        let bg = d.get("bg").and_then(|v| v.as_str()).unwrap_or("").to_string();
        if bg == "auto" || BG_KEYS.contains(&bg.as_str()) {
            out.bg = bg;
        }
        // 四参数各自夹到合法区间：坏值只影响它自己，别把整块设置作废
        if let Some(g) = d.get("glass").and_then(|v| v.as_object()) {
            let num = |k: &str, lo: f64, hi: f64| -> Option<f64> {
                g.get(k)
                    .and_then(|v| v.as_f64())
                    .map(|x| x.max(lo).min(hi))
            };
            if let Some(v) = num("alpha", 0.12, 0.92) {
                out.glass.alpha = v;
            }
            if let Some(v) = num("blur", 0.0, 48.0) {
                out.glass.blur = v;
            }
            if let Some(v) = num("grain", 0.0, 0.22) {
                out.glass.grain = v;
            }
            if let Some(v) = num("sat", 0.6, 1.8) {
                out.glass.sat = v;
            }
        }
    }
    out
}

pub fn effective_bg(cfg: &Value) -> String {
    let a = load(cfg);
    let key = if a.bg == "auto" {
        SKIN_DEFAULT_BG
            .iter()
            .find(|(s, _)| *s == a.skin)
            .map(|(_, k)| *k)
            .unwrap_or("")
            .to_string()
    } else {
        a.bg.clone()
    };
    if has_wall(cfg, &key) {
        key
    } else {
        String::new()
    }
}

/// `appearance.save()`：改皮肤 / 强调色 / 背景，落盘后**重新生成 CSS**。
///
/// 三条与 Python 保持一致的取舍，前端是按这些行为写的：
/// - 强调色存的是**调过明度**的值（`--pri` 当正文色时也要过 4.5:1），
///   所以返回值可能和传进来的 hex 不同；幂等，再调一次不变。
/// - `bg=custom` 只在图真存在时才认 —— 否则选了就是一片纯渐变，用户会以为没生效。
/// - 认不出的键 / 值一律忽略而不是报错：宁可保持原值，也别因为一张图没下好
///   就让整块设置存不上。
pub fn save(cfg: &Value, patch: &Value) -> Settings {
    let mut cur = load(cfg);
    if let Some(p) = patch.as_object() {
        if let Some(s) = p.get("skin").and_then(|v| v.as_str()) {
            let s = s.trim();
            if SKINS.contains(&s) {
                cur.skin = s.to_string();
            }
        }
        if let Some(a) = p.get("accent").and_then(|v| v.as_str()) {
            let h = norm_hex(a);
            if !h.is_empty() {
                cur.accent = tune(&h, false);
            }
        }
        if p.contains_key("bg") {
            let bg = p
                .get("bg")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .trim()
                .to_string();
            let known = bg == "auto"
                || (BG_KEYS.contains(&bg.as_str()) && (bg != "custom" || has_wall(cfg, "custom")));
            if known {
                cur.bg = bg;
            }
        }
        if let Some(g) = p.get("glass").and_then(|v| v.as_object()) {
            let num = |k: &str, lo: f64, hi: f64| -> Option<f64> {
                g.get(k)
                    .and_then(|v| v.as_f64())
                    .map(|x| x.max(lo).min(hi))
            };
            if let Some(v) = num("alpha", 0.12, 0.92) {
                cur.glass.alpha = v;
            }
            if let Some(v) = num("blur", 0.0, 48.0) {
                cur.glass.blur = v;
            }
            if let Some(v) = num("grain", 0.0, 0.22) {
                cur.glass.grain = v;
            }
            if let Some(v) = num("sat", 0.6, 1.8) {
                cur.glass.sat = v;
            }
        }
    }
    let body = serde_json::json!({
        "skin": cur.skin.clone(),
        "accent": cur.accent.clone(),
        "bg": cur.bg.clone(),
        "glass": {
            "alpha": cur.glass.alpha,
            "blur": cur.glass.blur,
            "grain": cur.glass.grain,
            "sat": cur.glass.sat,
        },
        "v": 3,
    });
    let p = json_path(cfg);
    if let Some(d) = p.parent() {
        let _ = std::fs::create_dir_all(d);
    }
    let _ = std::fs::write(&p, jsonio::dumps(&body, 1));
    // CSS 是「设置 → 制品」：写完 json 立刻重算，前端只要重挂 <link> 就能看到新色。
    sync(cfg);
    cur
}

/// 设置面板要的全部清单：皮肤四选、预设强调色八色、背景七张（含 custom）。
///
/// `GET /api/appearance` 与三条写接口的响应都走这里 —— 名字和说明只维护这一份。
/// 以前 `w1::appearance` 里另抄了一遍同样的列表，改一处漏一处只是时间问题。
pub fn state(cfg: &Value) -> Value {
    let a = load(cfg);
    let presets: [(&str, &str); 8] = [
        ("系统蓝", "#0a84ff"),
        ("靛紫", "#5451e8"),
        ("青", "#0d8f86"),
        ("绿", "#0f8f56"),
        ("琥珀", "#a86a04"),
        ("朱红", "#cf3a3a"),
        ("玫红", "#cc2e76"),
        ("石墨（默认）", "#3b4252"),   // DEFAULT_ACCENT：不选就是这一颗
    ];
    let preset_bgs: [(&str, &str, &str); 17] = [
        ("dawn", "晨光", "暖米金主光，拟物默认"),
        ("mist", "冷雾", "冷蓝紫雾，毛玻璃默认"),
        ("glass", "玻璃", "冷色折射，液态玻璃默认"),
        ("dusk", "暮色", "深靛紫，暗色模式最好看"),
        ("moss", "苔原", "灰绿米白，低饱和"),
        ("graphite", "石墨", "中性灰，最不抢戏"),
        ("clay", "陶土", "赤陶暖橙，晒过的墙"),
        ("sakura", "樱雾", "淡粉起雾，柔和不腻"),
        ("olive", "橄榄", "黄绿低饱和，比苔原更暖"),
        ("ember", "余烬", "深橙褐，暗色模式压得住"),
        ("linen", "亚麻", "暖米灰，比石墨暖一档"),
        ("lilies", "睡莲", "莫奈：浮在水面的紫与青"),
        ("bridge", "日本桥", "莫奈：幽绿拱影，奇幻默认"),
        ("poppies", "罂粟田", "莫奈：绿野里的一串红"),
        ("sunrise", "日出·印象", "莫奈：雾港里的一枚橘点，机甲默认"),
        ("haystack", "干草堆", "莫奈：金色夕照与长影"),
        ("snow", "雪村", "莫奈：蓝白雪道，冷而安静"),
    ];

    let mut bgs: Vec<Value> = preset_bgs
        .iter()
        .map(|(k, n, d)| {
            json!({
                "key": k, "name": n, "note": d,
                "has": has_wall(cfg, k), "ver": wall_ver(cfg, k)
            })
        })
        .collect();
    bgs.push(json!({
        "key": "custom", "name": "自定义", "note": "自己传图，只留这一张",
        "has": has_wall(cfg, "custom"), "ver": wall_ver(cfg, "custom")
    }));

    json!({
        "skin": a.skin,
        "accent": a.accent,
        "bg": a.bg,
        "glass": {
            "alpha": a.glass.alpha,
            "blur": a.glass.blur,
            "grain": a.glass.grain,
            "sat": a.glass.sat,
        },
        "v": 3,
        "skins": [
            { "id": "classic", "name": "经典", "note": "中性 slate 底 + 细描边卡；主色跟强调色" },
            { "id": "g1", "name": "拟物", "note": "Aqua / iOS 6：亚麻底、斜面高光、小圆角" },
            { "id": "g2", "name": "扁平毛玻璃", "note": "iOS 7–18：色块 + vibrancy，密度最高" },
            { "id": "g3", "name": "液态玻璃", "note": "iOS 26：镜面白边、大圆角、字重更粗" },
            { "id": "mecha", "name": "太空机甲", "note": "透明聚碳酸酯壳 + 拉丝金属边 + 青色 HUD 角标" },
            { "id": "stone", "name": "岩石", "note": "哑光砂砾、凹陷内阴影、苔绿" },
            { "id": "cthulhu", "name": "深渊", "note": "克苏鲁：墨绿深水、油膜虹彩边、有机半径" },
            { "id": "vampire", "name": "吸血鬼", "note": "黑红丝绒、铜线描边、衬线标题、锐角" },
            { "id": "fantasy", "name": "奇幻", "note": "暮紫底、金线双描边、四角符点" },
        ],
        "presets": presets.iter().map(|(n, h)| json!({"name": n, "hex": h})).collect::<Vec<_>>(),
        "bgs": bgs,
        "bg_eff": effective_bg(cfg),
        "skin_bg": {
            "classic": "", "g1": "dawn", "g2": "mist", "g3": "glass",
            "mecha": "sunrise", "stone": "", "cthulhu": "lilies",
            "vampire": "", "fantasy": "bridge"
        },
    })
}

// ---------------------------------------------------------------- 强调色

fn rgb(h: &str) -> (f64, f64, f64) {
    let h = h.trim_start_matches('#');
    let g = |i: usize| -> f64 {
        u8::from_str_radix(&h[i..i + 2], 16).unwrap_or(0) as f64 / 255.0
    };
    (g(0), g(2), g(4))
}

fn hex_of((r, g, b): (f64, f64, f64)) -> String {
    let f = |v: f64| -> i64 {
        let x = crate::routes::u::util::py_round(v * 255.0);
        x.clamp(0.0, 255.0) as i64
    };
    format!("#{:02x}{:02x}{:02x}", f(r), f(g), f(b))
}

/// Python `colorsys.rgb_to_hls`
fn rgb_to_hls(r: f64, g: f64, b: f64) -> (f64, f64, f64) {
    let maxc = r.max(g).max(b);
    let minc = r.min(g).min(b);
    let sum = maxc + minc;
    let range = maxc - minc;
    let l = sum / 2.0;
    if range == 0.0 {
        return (0.0, l, 0.0);
    }
    let s = if l <= 0.5 { range / sum } else { range / (2.0 - maxc - minc) };
    let rc = (maxc - r) / range;
    let gc = (maxc - g) / range;
    let bc = (maxc - b) / range;
    let h = if r == maxc {
        bc - gc
    } else if g == maxc {
        2.0 + rc - bc
    } else {
        4.0 + gc - rc
    };
    let h = (h / 6.0) % 1.0;
    let h = if h < 0.0 { h + 1.0 } else { h };
    (h, l, s)
}

/// Python `colorsys.hls_to_rgb`
fn hls_to_rgb(h: f64, l: f64, s: f64) -> (f64, f64, f64) {
    if s == 0.0 {
        return (l, l, l);
    }
    let m2 = if l <= 0.5 { l * (1.0 + s) } else { l + s - (l * s) };
    let m1 = 2.0 * l - m2;
    let hue = |mut h: f64| -> f64 {
        if h < 0.0 {
            h += 1.0;
        }
        if h > 1.0 {
            h -= 1.0;
        }
        if h * 6.0 < 1.0 {
            m1 + (m2 - m1) * h * 6.0
        } else if h * 2.0 < 1.0 {
            m2
        } else if h * 3.0 < 2.0 {
            m1 + (m2 - m1) * (2.0 / 3.0 - h) * 6.0
        } else {
            m1
        }
    };
    (hue(h + 1.0 / 3.0), hue(h), hue(h - 1.0 / 3.0))
}

fn lum(h: &str) -> f64 {
    let f = |c: f64| -> f64 {
        if c <= 0.03928 {
            c / 12.92
        } else {
            ((c + 0.055) / 1.055).powf(2.4)
        }
    };
    let (r, g, b) = rgb(h);
    0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b)
}

fn contrast(a: &str, b: &str) -> f64 {
    let la = lum(a);
    let lb = lum(b);
    let (hi, lo) = if la > lb { (la, lb) } else { (lb, la) };
    (hi + 0.05) / (lo + 0.05)
}

fn tune_floor(hh: f64, ss: f64, bg: &str, mut lo: f64, mut hi: f64, dark: bool) -> String {
    let target = 3.4;
    let mut best: Option<String> = None;
    for _ in 0..18 {
        let mid = (lo + hi) / 2.0;
        let cand = hex_of(hls_to_rgb(hh, mid, ss));
        let ok = contrast(&cand, bg) >= target;
        if ok {
            best = Some(cand);
            if dark {
                hi = mid;
            } else {
                lo = mid;
            }
        } else if dark {
            lo = mid;
        } else {
            hi = mid;
        }
    }
    best.unwrap_or_else(|| hex_of(hls_to_rgb(hh, 0.45, ss)))
}

pub fn tune(h: &str, dark: bool) -> String {
    let (r, g, b) = rgb(h);
    let (hh, ll, ss) = rgb_to_hls(r, g, b);
    let bg = if dark { "#0c1016" } else { "#ffffff" };
    let at = |level: f64| hex_of(hls_to_rgb(hh, level, ss));
    if contrast(&at(ll), bg) >= 3.4 {
        return at(ll);
    }
    tune_floor(hh, ss, bg, 0.0, 1.0, dark)
}

// ---------------------------------------------------------------- CSS 生成

fn wall_block(cfg: &Value) -> String {
    let a = load(cfg);
    let ver = wall_ver(cfg, "custom");
    let light_tpl = format!("{VEIL_LIGHT}, url(\"/__wall/@@K@@.jpg@@V@@\")");
    let dark_tpl = format!("{VEIL_DARK}, url(\"/__wall/@@K@@.jpg@@V@@\")");
    let fill = |tpl: &str, k: &str| -> String {
        tpl.replace("@@K@@", k)
            .replace("@@V@@", if k == "custom" { &ver } else { "" })
    };
    let mut lines: Vec<String> = Vec::new();
    if a.bg == "auto" {
        for (skin, key) in SKIN_DEFAULT_BG.iter() {
            if key.is_empty() || !has_wall(cfg, key) {
                continue;
            }
            lines.push(format!(
                ":root[data-skin=\"{skin}\"]{{--wall:{}}}",
                fill(&light_tpl, key)
            ));
            lines.push(format!(
                ":root[data-skin=\"{skin}\"][data-theme=\"dark\"]{{--wall:{}}}",
                fill(&dark_tpl, key)
            ));
        }
    } else if has_wall(cfg, &a.bg) {
        let k = a.bg.clone();
        lines.push(format!(":root{{--wall:{}}}", fill(&light_tpl, &k)));
        lines.push(format!(
            ":root[data-theme=\"dark\"]{{--wall:{}}}",
            fill(&dark_tpl, &k)
        ));
    }
    lines.push(CLASSIC_BODY.to_string());
    format!("{WALL_HEAD}{}\n", lines.join("\n"))
}

fn accent_block(light: &str, dark: &str) -> String {
    ACCENT_TPL.replace("@@LIGHT@@", light).replace("@@DARK@@", dark)
}

/// 毛玻璃四参数 → CSS 变量，只在 `g2` 生效。
///
/// 为什么要单独一段：四个值是可调的，不能写死在 `appearance_skins.css` 里。
/// 卡片底色用 `--glass-alpha` 覆盖掉 g2 的 `--card`，模糊/饱和挂 backdrop-filter，
/// 颗粒是一张 feTurbulence 生成的噪点图 —— 全是程序化的，换壁纸也跟得上。
fn glass_block(a: &Settings) -> String {
    format!(
        r#"
/* ===================== 毛玻璃四参数（g2） ===================== */
:root{{
  --glass-alpha:{alpha}; --glass-blur:{blur}px;
  --glass-grain:{grain}; --glass-sat:{sat};
}}
:root[data-skin="g2"]{{
  --card:rgb(255 255 255 / var(--glass-alpha));
  --card2:rgb(255 255 255 / calc(var(--glass-alpha) * .86));
}}
:root[data-skin="g2"][data-theme="dark"]{{
  --card:rgb(28 33 42 / var(--glass-alpha));
  --card2:rgb(36 42 52 / calc(var(--glass-alpha) * .82));
}}
:root[data-skin="g2"] .card,
:root[data-skin="g2"] .side,
:root[data-skin="g2"] .pill{{
  position:relative;
  backdrop-filter:blur(var(--glass-blur)) saturate(var(--glass-sat));
  -webkit-backdrop-filter:blur(var(--glass-blur)) saturate(var(--glass-sat));
}}
:root[data-skin="g2"] .card::after{{
  content:"";position:absolute;inset:0;border-radius:inherit;pointer-events:none;
  background-image:url("data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' width='140' height='140'><filter id='n'><feTurbulence type='fractalNoise' baseFrequency='.9' numOctaves='3'/></filter><rect width='140' height='140' filter='url(%23n)'/></svg>");
  background-size:140px 140px;mix-blend-mode:overlay;opacity:var(--glass-grain);
}}
"#,
        alpha = format!("{:.3}", a.glass.alpha),
        blur = format!("{:.1}", a.glass.blur),
        grain = format!("{:.3}", a.glass.grain),
        sat = format!("{:.2}", a.glass.sat),
    )
}

pub fn css(cfg: &Value) -> String {
    let a = load(cfg);
    let eff = effective_bg(cfg);
    let head = format!(
        "/* 由 pocket/appearance.py 生成 —— 别手改，改 json 或设置面板。\n   皮肤 {} · 强调色 {} · 背景 {}{} · 生成于 {} */\n",
        a.skin,
        a.accent,
        a.bg,
        if eff.is_empty() {
            String::new()
        } else {
            format!("（{eff}）")
        },
        chrono::Local::now().format("%Y-%m-%d %H:%M:%S"),
    );
    format!(
        "{head}{SKINS_CSS}{}{}{}",
        wall_block(cfg),
        glass_block(&a),
        accent_block(&tune(&a.accent, false), &tune(&a.accent, true))
    )
}

/// `appmod.sync()`：生成并落盘，返回内容。
pub fn sync(cfg: &Value) -> String {
    let text = css(cfg);
    let p = css_path(cfg);
    if let Some(parent) = p.parent() {
        let _ = std::fs::create_dir_all(parent);
    }
    let _ = std::fs::write(&p, text.as_bytes());
    text
}

pub fn bootstrap(cfg: &Value, href: &str) -> String {
    let a = load(cfg);
    format!(
        "<link rel=\"stylesheet\" href=\"{href}\">\n<script>(function(){{document.documentElement.dataset.skin={};}})();</script>\n",
        serde_json::to_string(&a.skin).unwrap_or_else(|_| "\"classic\"".to_string())
    )
}
