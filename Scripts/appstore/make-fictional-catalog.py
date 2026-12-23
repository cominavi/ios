#!/usr/bin/env python3
"""Make a fictional copy of the C104 demo catalog for App Store screenshots.

Every circle name, kana, pen name, book name, description, memo, link and
X/pixiv handle is replaced with invented Japanese doujin-circle data, and
every circle cut is replaced with an original generated card (soft colour,
a simple geometric motif, the invented circle name and pen name). Space positions, genres, days, IDs and the hall map are unchanged, so
the scenarios' plans and favourites still point at the same spaces.

The output never goes into Git. Run it with uv, which brings Pillow:

    uv run --with pillow python3 Scripts/appstore/make-fictional-catalog.py \
        --source ComiNavi/Resources/DemoCatalogs/C104 \
        --out ../../build/appstore-shots/fictional-catalog

Then launch a Debug scenario with
`-cominavi-scenario-fictional-catalog <absolute out directory>`
(docs/agent-debugging.md).
"""

from __future__ import annotations

import argparse
import colorsys
import hashlib
import io
import json
import multiprocessing
import random
import shutil
import sqlite3
import sys
from pathlib import Path

MAIN = "demo-c104-main.sqlite"
IMAGES = "demo-c104-images.sqlite"
SEED = 20261223

# ---------------------------------------------------------------- names ---

# (written form, katakana reading). None of these is meant to be a real
# circle; generated names that equal a name in the source catalog are skipped.
NOUNS = [
    ("ひつじ雲", "ヒツジグモ"), ("月見", "ツキミ"), ("夜更かし", "ヨフカシ"), ("星屑", "ホシクズ"),
    ("紙ひこうき", "カミヒコウキ"), ("小鳥", "コトリ"), ("白詰草", "シロツメクサ"), ("金平糖", "コンペイトウ"),
    ("灯台", "トウダイ"), ("雨宿り", "アマヤドリ"), ("木漏れ日", "コモレビ"), ("青嵐", "アオアラシ"),
    ("夕凪", "ユウナギ"), ("硝子玉", "ガラスダマ"), ("綿雲", "ワタグモ"), ("三日月", "ミカヅキ"),
    ("潮騒", "シオサイ"), ("花冷え", "ハナビエ"), ("箱庭", "ハコニワ"), ("鉛筆", "エンピツ"),
    ("活版", "カッパン"), ("方舟", "ハコブネ"), ("風見鶏", "カザミドリ"), ("水たまり", "ミズタマリ"),
    ("ペンギン", "ペンギン"), ("しろくま", "シロクマ"), ("ハリネズミ", "ハリネズミ"), ("こたつ", "コタツ"),
    ("ゆきだるま", "ユキダルマ"), ("宵闇", "ヨイヤミ"), ("朝凪", "アサナギ"), ("蛍火", "ホタルビ"),
    ("春雷", "シュンライ"), ("秋桜", "コスモス"), ("藍色", "アイイロ"), ("檸檬", "レモン"),
    ("苺ミルク", "イチゴミルク"), ("ソーダ水", "ソーダスイ"), ("プリズム", "プリズム"), ("ミルクティー", "ミルクティー"),
    ("ビスケット", "ビスケット"), ("アネモネ", "アネモネ"), ("カモミール", "カモミール"), ("ラムネ", "ラムネ"),
    ("さかな", "サカナ"), ("くじら", "クジラ"), ("こぐま", "コグマ"), ("うさぎ", "ウサギ"),
    ("きつね", "キツネ"), ("たぬき", "タヌキ"), ("ふくろう", "フクロウ"), ("歯車", "ハグルマ"),
    ("螺子", "ネジ"), ("真空管", "シンクウカン"), ("路地裏", "ロジウラ"), ("屋根裏", "ヤネウラ"),
    ("終電", "シュウデン"), ("始発", "シハツ"), ("鉄塔", "テットウ"), ("観覧車", "カンランシャ"),
    ("天文台", "テンモンダイ"), ("植物園", "ショクブツエン"), ("温室", "オンシツ"), ("砂時計", "スナドケイ"),
    ("万華鏡", "マンゲキョウ"), ("望遠鏡", "ボウエンキョウ"), ("ひまわり", "ヒマワリ"), ("あじさい", "アジサイ"),
    ("すずらん", "スズラン"), ("つばめ", "ツバメ"), ("かもめ", "カモメ"), ("流れ星", "ナガレボシ"),
    ("夏蜜柑", "ナツミカン"), ("白昼夢", "ハクチュウム"), ("海月", "クラゲ"), ("文鳥", "ブンチョウ"),
    ("焼き菓子", "ヤキガシ"), ("鍵盤", "ケンバン"), ("かざぐるま", "カザグルマ"), ("ゆうやけ", "ユウヤケ"),
    ("星座", "セイザ"), ("灯籠", "トウロウ"), ("和紙", "ワシ"), ("古時計", "フルドケイ"),
]

SUFFIXES = [
    ("工房", "コウボウ"), ("堂", "ドウ"), ("屋", "ヤ"), ("舎", "シャ"), ("書房", "ショボウ"),
    ("研究所", "ケンキュウジョ"), ("喫茶", "キッサ"), ("文庫", "ブンコ"), ("ラボ", "ラボ"), ("組", "グミ"),
    ("商店", "ショウテン"), ("製作所", "セイサクショ"), ("倶楽部", "クラブ"), ("通信", "ツウシン"), ("座", "ザ"),
    ("亭", "テイ"), ("日和", "ビヨリ"), ("ノート", "ノート"), ("スタジオ", "スタジオ"), ("同好会", "ドウコウカイ"),
    ("観測所", "カンソクジョ"), ("編集部", "ヘンシュウブ"), ("の庭", "ノニワ"), ("のしっぽ", "ノシッポ"),
    ("の箱", "ノハコ"), ("と珈琲", "トコーヒー"), ("印刷所", "インサツジョ"), ("雑貨店", "ザッカテン"),
]

ADJECTIVES = [
    ("しずかな", "シズカナ"), ("ちいさな", "チイサナ"), ("まよなかの", "マヨナカノ"), ("はじまりの", "ハジマリノ"),
    ("とおくの", "トオクノ"), ("ねむたい", "ネムタイ"), ("あおい", "アオイ"), ("ひみつの", "ヒミツノ"),
    ("やさしい", "ヤサシイ"), ("まるい", "マルイ"), ("ふしぎな", "フシギナ"), ("きらきら", "キラキラ"),
    ("ゆらゆら", "ユラユラ"), ("ほしふる", "ホシフル"), ("ひだまりの", "ヒダマリノ"), ("あさやけ", "アサヤケ"),
]

EN_FIRST = [
    ("Little", "リトル"), ("Paper", "ペーパー"), ("Blue", "ブルー"), ("Quiet", "クワイエット"),
    ("Velvet", "ベルベット"), ("Neon", "ネオン"), ("Lemon", "レモン"), ("Midnight", "ミッドナイト"),
    ("Silver", "シルバー"), ("Tiny", "タイニー"), ("Honey", "ハニー"), ("Cloudy", "クラウディ"),
    ("Mellow", "メロウ"), ("Pastel", "パステル"),
]
EN_SECOND = [
    ("Lantern", "ランタン"), ("Garden", "ガーデン"), ("Atelier", "アトリエ"), ("Factory", "ファクトリー"),
    ("Parade", "パレード"), ("Tide", "タイド"), ("Orbit", "オービット"), ("Bakery", "ベーカリー"),
    ("Library", "ライブラリー"), ("Signal", "シグナル"), ("Harbor", "ハーバー"), ("Works", "ワークス"),
    ("Note", "ノート"), ("Planet", "プラネット"),
]

FAMILY = [
    "月岡", "春野", "白石", "藤宮", "七瀬", "水無月", "日向", "早瀬", "桐島", "朝霧", "柚木", "秋月",
    "鳴海", "霧島", "葉月", "宮坂", "小野寺", "東雲", "星野", "雪村", "芹沢", "森川", "千早", "夏目",
    "青葉", "結城", "高瀬", "真白", "望月", "花村",
]
GIVEN = [
    "しの", "こはる", "ゆず", "みなと", "あおい", "つむぎ", "りん", "ほたる", "なぎ", "かえで", "ましろ",
    "ちひろ", "すず", "いろは", "そら", "ひなた", "あかり", "ことね", "れい", "みお", "ゆき", "はる",
    "ナギ", "リオ", "トワ", "ユウ", "カイ",
]
HANDLE_NAMES = [
    "ぽち", "もぐ太", "kuro", "ハルカ", "ねむ", "あめ玉", "とうふ", "ゆきみ", "みかん", "おもち",
    "しろ", "ぴよ", "モカ", "こむぎ", "はっか", "ぬい", "まめ", "あんず", "Tomo", "mint", "sora",
    "ちゃこ", "くるみ", "ゆっこ", "ぺんぺん",
]

THEMES = [
    "喫茶店", "植物", "星空", "海辺の町", "鉄道", "魔法使い", "料理", "学園", "雨の日", "夏休み",
    "図書館", "宇宙", "ロボット", "和菓子", "旅", "天気", "鳥", "金魚", "灯台", "お祭り", "雪国",
    "パン屋", "妖怪", "探偵", "深海", "花屋",
]
# "猫" is the screenshot search query, so it stays rare: see SEARCH_NAMES.
CAT_THEME_PROBABILITY = 0.0012
PLACES = ["北の港町", "瀬戸内の島", "山あいの温泉地", "海沿いのローカル線", "雪国の小さな駅", "南の島", "古い城下町"]

TEMPLATES = {
    "original": [
        "一次創作の漫画本を頒布します。", "オリジナルの{theme}漫画を描いています。",
        "創作漫画「{title}」の新刊があります。", "{theme}をテーマにした一次創作イラスト集です。",
        "短編漫画をまとめた創作本を出します。", "{theme}が舞台の創作小説本です。",
    ],
    "game": [
        "オリジナルのボードゲームを頒布します。", "ゲームのファンアート本です。", "ドット絵のイラスト集を出します。",
        "インディーゲームの体験版を頒布します。", "{theme}が出てくるゲームの攻略メモ本です。",
        "カードゲームの拡張セットを持っていきます。",
    ],
    "fan": [
        "キャラクターイラスト本を頒布します。", "ほのぼの日常漫画です。", "{theme}がテーマのイラスト本です。",
        "推しを描いたフルカラー本です。", "小説本とポストカードがあります。", "{theme}パロディのギャグ漫画です。",
    ],
    "review": [
        "{theme}についての評論・解説本です。", "{theme}の調査レポートをまとめた本です。",
        "データで読む{theme}の本を出します。", "{theme}の歴史をまとめた資料本です。",
    ],
    "travel": [
        "{place}を巡った旅行記です。", "鉄道写真集を頒布します。", "{place}の駅舎をスケッチした本です。",
        "飛行機と空港の写真本です。", "{place}の路線バス乗り歩き記録です。",
    ],
    "media": [
        "オリジナル楽曲のCDを頒布します。", "{theme}をイメージした音楽CDです。", "映画の感想をまとめた本です。",
        "ラジオ番組風のトーク本です。",
    ],
    "cosplay": ["コスプレ写真集を頒布します。", "{theme}をテーマにした写真集です。", "ロケ撮影の写真集です。"],
    "illust": [
        "フルカラーイラスト集を頒布します。", "キャラクターイラスト本です。", "{theme}がテーマのイラスト本です。",
        "描きおろしイラストとラフ画の本です。",
    ],
    "other": [
        "{theme}のグッズを頒布します。", "手作りアクセサリーとステッカーがあります。", "{theme}のZINEを作りました。",
        "活版印刷のポストカードを頒布します。",
    ],
}
EXTRAS = [
    "ポストカードもあります。", "アクリルキーホルダーを持っていきます。", "既刊もあります。",
    "ステッカーを無料配布します。", "新刊はフルカラーです。", "お品書きは後日お知らせします。",
    "通販も予定しています。", "", "", "", "",
]
TITLES = ["{theme}のある暮らし", "{theme}と私", "はじめての{theme}", "{theme}の本", "{theme}ノート"]

GENRE_CATEGORY = {
    111: "original", 112: "original", 113: "original", 114: "original", 115: "original", 116: "other",
    211: "game", 212: "game", 213: "game", 300: "game", 311: "game", 312: "game", 313: "game",
    315: "game", 321: "game", 600: "review", 611: "travel", 700: "media", 711: "media",
    911: "cosplay", 912: "illust", 900: "other", 999: "other",
}

# Genre labels that name a real franchise get a generic label. The codes stay.
GENRE_LABELS = {
    221: "ゲーム(伝奇)", 232: "アイドル(ゲーム)", 233: "スクールアイドル", 234: "弾幕シューティング",
    321: "ゲーム(RPG大作)", 331: "ブラウザゲーム(艦船)", 332: "ブラウザゲーム(刀剣)",
    334: "ゲーム(シューティング)", 335: "ゲーム(育成)", 336: "ゲーム(学園RPG)",
    400: "FC(少年誌)", 531: "アニメ(ロボット)", 532: "アニメ(ヒーロー)", 535: "アニメ(戦車)",
    836: "FC(ミステリー)",
}


def rename_genres(db) -> None:
    for code, label in GENRE_LABELS.items():
        db.execute("UPDATE ComiketGenreWC SET name=? WHERE code=?", (label, code))


# The circles the Debug scenarios name (ScenarioSeed.swift,
# ScenarioSummerRunSeed.swift), by public WCId, with hand-written data.
FEATURED = {
    19016572: ("星屑観測所", "ホシクズカンソクジョ", "月岡しの", "星空と灯台をテーマにしたオリジナルゲームの設定資料集です。新刊はフルカラーイラスト本。", "planet"),
    19019013: ("夜更かし喫茶", "ヨフカシキッサ", "霧島ナギ", "深夜の喫茶店が舞台のノベルゲーム本を頒布します。アクリルスタンドもあります。", "moon"),
    19002241: ("植物園ノート", "ショクブツエンノート", "日向つむぎ", "植物と小さな生きもののドット絵ゲーム本です。ステッカーも持っていきます。", "flower"),
    19016750: ("硝子玉書房", "ガラスダマショボウ", "七瀬あおい", "ゲームのシナリオ小説本です。既刊もあります。", "dots"),
    19016052: ("苺大福商店", "イチゴダイフクショウテン", "ゆずもち", "和菓子モチーフのアクリルキーホルダーとステッカーです。", "confetti"),
    19000612: ("黒猫ラボ", "クロネコラボ", "早瀬りん", "猫が主人公のパズルゲーム本です。猫のポストカードもあります。", "cat"),
    19009733: ("紙ひこうき文庫", "カミヒコウキブンコ", "秋月ほたる", "ゲームの風景を描いたイラスト集です。色紙も少しだけ持っていきます。", "stripes"),
    19019574: ("真空管通信", "シンクウカンツウシン", "kuro", "レトロPC風のミニゲームを収録したディスクを頒布します。", "grid"),
    19005943: ("くじら舎", "クジラシャ", "水無月ましろ", "海の生きものが出てくるゲームのイラスト本です。", "waves"),
    19015516: ("プリズム工房", "プリズムコウボウ", "白石ことね", "光と色をテーマにしたイラスト集です。", "confetti"),
    19023725: ("ソーダ水日和", "ソーダスイビヨリ", "春野こはる", "夏をテーマにしたフルカラーイラスト集です。", "waves"),
    19000826: ("Little Lantern", "リトルランタン", "藤宮ゆず", "ランタンの灯りをテーマにしたイラスト本とグッズセットです。", "moon"),
    19002261: ("歯車製作所", "ハグルマセイサクショ", "桐島かえで", "スチームパンク風のキャラクターイラスト集です。", "grid"),
    19012781: ("砂時計堂", "スナドケイドウ", "朝霧すず", "夏セットはイラスト本とポストカードのセットです。", "mountains"),
    19002498: ("こぐま座", "コグマザ", "柚木みなと", "星座をモチーフにしたイラスト本です。", "planet"),
    19008504: ("温室日和", "オンシツビヨリ", "葉月ちひろ", "植物と女の子のイラスト集です。", "flower"),
    19023744: ("万華鏡スタジオ", "マンゲキョウスタジオ", "鳴海りお", "フルカラーのアクリルスタンドを頒布します。", "confetti"),
    19000246: ("金平糖倶楽部", "コンペイトウクラブ", "柊ましろ", "学園もののほのぼの漫画本です。", "dots"),
    19000247: ("金平糖倶楽部", "コンペイトウクラブ", "柊ましろ", "学園もののほのぼの漫画本です。", "dots"),
    19023379: ("路地裏編集部", "ロジウラヘンシュウブ", "早乙女れい", "日常系の4コマ本です。", "stripes"),
    19005091: ("Paper Parade", "ペーパーパレード", "星野いろは", "紙もののグッズとイラスト本です。", "confetti"),
    19004453: ("ひだまり食堂", "ヒダマリショクドウ", "森川はる", "ごはんがおいしい日常漫画です。", "mountains"),
}

# Day 1 circles that get a 猫 name, so the search 猫 finds names as well as
# descriptions. (name, kana, motif)
SEARCH_NAMES = [
    ("猫舌書房", "ネコジタショボウ", "cat"), ("三毛猫喫茶", "ミケネコキッサ", "cat"),
    ("猫と金平糖", "ネコトコンペイトウ", "cat"), ("猫町通信", "ネコマチツウシン", "cat"),
    ("ねむり猫工房", "ネムリネココウボウ", "cat"),
]

# ---------------------------------------------------------------- romaji ---

_ROMAJI = {
    "キャ": "kya", "キュ": "kyu", "キョ": "kyo", "シャ": "sha", "シュ": "shu", "ショ": "sho",
    "チャ": "cha", "チュ": "chu", "チョ": "cho", "ニャ": "nya", "ニュ": "nyu", "ニョ": "nyo",
    "ヒャ": "hya", "ヒュ": "hyu", "ヒョ": "hyo", "ミャ": "mya", "ミュ": "myu", "ミョ": "myo",
    "リャ": "rya", "リュ": "ryu", "リョ": "ryo", "ギャ": "gya", "ギュ": "gyu", "ギョ": "gyo",
    "ジャ": "ja", "ジュ": "ju", "ジョ": "jo", "ビャ": "bya", "ビュ": "byu", "ビョ": "byo",
    "ピャ": "pya", "ピュ": "pyu", "ピョ": "pyo", "ティ": "ti", "ディ": "di", "ファ": "fa",
    "フィ": "fi", "フェ": "fe", "フォ": "fo", "ウィ": "wi", "ウェ": "we", "ウォ": "wo",
    "ア": "a", "イ": "i", "ウ": "u", "エ": "e", "オ": "o", "カ": "ka", "キ": "ki", "ク": "ku",
    "ケ": "ke", "コ": "ko", "サ": "sa", "シ": "shi", "ス": "su", "セ": "se", "ソ": "so",
    "タ": "ta", "チ": "chi", "ツ": "tsu", "テ": "te", "ト": "to", "ナ": "na", "ニ": "ni",
    "ヌ": "nu", "ネ": "ne", "ノ": "no", "ハ": "ha", "ヒ": "hi", "フ": "fu", "ヘ": "he",
    "ホ": "ho", "マ": "ma", "ミ": "mi", "ム": "mu", "メ": "me", "モ": "mo", "ヤ": "ya",
    "ユ": "yu", "ヨ": "yo", "ラ": "ra", "リ": "ri", "ル": "ru", "レ": "re", "ロ": "ro",
    "ワ": "wa", "ヲ": "wo", "ン": "n", "ガ": "ga", "ギ": "gi", "グ": "gu", "ゲ": "ge",
    "ゴ": "go", "ザ": "za", "ジ": "ji", "ズ": "zu", "ゼ": "ze", "ゾ": "zo", "ダ": "da",
    "ヂ": "ji", "ヅ": "zu", "デ": "de", "ド": "do", "バ": "ba", "ビ": "bi", "ブ": "bu",
    "ベ": "be", "ボ": "bo", "パ": "pa", "ピ": "pi", "プ": "pu", "ペ": "pe", "ポ": "po",
    "ヴ": "vu",
}


def romaji(kana: str) -> str:
    out, i, double = [], 0, False
    while i < len(kana):
        pair, ch = kana[i:i + 2], kana[i]
        if ch == "ッ":
            double, i = True, i + 1
            continue
        if ch == "ー":
            i += 1
            continue
        syllable = _ROMAJI.get(pair) if len(pair) == 2 else None
        step = 2 if syllable else 1
        syllable = syllable or _ROMAJI.get(ch, "")
        if double and syllable:
            syllable = syllable[0] + syllable
        double = False
        out.append(syllable)
        i += step
    return "".join(out)


# ------------------------------------------------------------- the data ---

def make_names(rng: random.Random, real_names: set[str], count: int) -> list[tuple[str, str]]:
    """`count` distinct invented (name, kana) pairs, short patterns first."""
    reserved = {f[0] for f in FEATURED.values()} | {s[0] for s in SEARCH_NAMES}
    pools: list[list[tuple[str, str]]] = []
    pools.append([(n + s, nk + sk) for n, nk in NOUNS for s, sk in SUFFIXES])
    pools.append([(a + n, ak + nk) for a, ak in ADJECTIVES for n, nk in NOUNS])
    pools.append([(f"{a} {b}", ak + bk) for a, ak in EN_FIRST for b, bk in EN_SECOND])
    pools.append([(n + "と" + m, nk + "ト" + mk) for n, nk in NOUNS for m, mk in NOUNS if n != m])
    pools.append([(n + b, nk + bk) for n, nk in NOUNS for b, bk in EN_SECOND])
    pools.append([(a + n + s, ak + nk + sk) for a, ak in ADJECTIVES for n, nk in NOUNS for s, sk in SUFFIXES])
    seen: set[str] = set()
    result: list[tuple[str, str]] = []
    for pool in pools:
        rng.shuffle(pool)
        for name, kana in pool:
            if name in seen or name in reserved or name in real_names or "猫" in name:
                continue
            seen.add(name)
            result.append((name, kana))
    if len(result) < count:
        raise SystemExit(f"only {len(result)} names for {count} circles")
    # The short patterns come first; mix them so neighbouring spaces do not
    # all look alike. The caller gives them to the halls screenshots show.
    head = result[:count]
    short = [n for n in head if len(n[0]) <= 8]
    long = [n for n in head if len(n[0]) > 8]
    rng.shuffle(short)
    rng.shuffle(long)
    return short + long


def pen_name(rng: random.Random) -> str:
    if rng.random() < 0.3:
        return rng.choice(HANDLE_NAMES)
    return rng.choice(FAMILY) + rng.choice(GIVEN)


def description(rng: random.Random, category: str) -> tuple[str, str]:
    theme = "猫" if rng.random() < CAT_THEME_PROBABILITY else rng.choice(THEMES)
    title = rng.choice(TITLES).format(theme=theme)
    template = rng.choice(TEMPLATES[category])
    text = template.format(theme=theme, title=title, place=rng.choice(PLACES))
    extra = rng.choice(EXTRAS)
    if rng.random() < 0.12:
        text = ""
    elif extra:
        text += extra
    book = title if "{title}" in template or rng.random() < 0.4 else ""
    return text, book


# ------------------------------------------------------------- the cuts ---

FONT_DIR = "/System/Library/Fonts"
FONTS = {
    "gothic-bold": (f"{FONT_DIR}/ヒラギノ角ゴシック W6.ttc", 0),
    "gothic-heavy": (f"{FONT_DIR}/ヒラギノ角ゴシック W8.ttc", 0),
    "gothic": (f"{FONT_DIR}/ヒラギノ角ゴシック W3.ttc", 0),
    "maru": (f"{FONT_DIR}/ヒラギノ丸ゴ ProN W4.ttc", 0),
    "mincho": (f"{FONT_DIR}/ヒラギノ明朝 ProN.ttc", 1),
}
HUES = [0.0, 0.03, 0.08, 0.12, 0.17, 0.28, 0.36, 0.45, 0.52, 0.58, 0.64, 0.72, 0.8, 0.88, 0.94]
MOTIFS = ["planet", "waves", "dots", "mountains", "cat", "flower", "stripes", "moon", "grid", "confetti"]
CATEGORY_MOTIFS = {
    "original": ["planet", "moon", "flower", "mountains", "confetti"],
    "game": ["grid", "confetti", "planet", "dots"],
    "fan": ["dots", "flower", "confetti", "stripes", "moon"],
    "review": ["grid", "stripes", "dots"],
    "travel": ["mountains", "waves", "stripes"],
    "media": ["waves", "dots", "moon"],
    "cosplay": ["flower", "stripes", "confetti"],
    "illust": ["flower", "planet", "confetti", "moon", "dots"],
    "other": ["confetti", "dots", "flower", "grid"],
}
# A cut is designed on the Circle.ms 180 x 256 grid, drawn at S x and stored at
# OUT x (360 x 512), so that a large gallery cell or a zoomed slide stays sharp.
W, H, S, OUT = 180, 256, 3, 2

_font_cache: dict = {}


def font(kind: str, size: float):
    from PIL import ImageFont

    key = (kind, round(size * S))
    if key not in _font_cache:
        path, index = FONTS[kind]
        _font_cache[key] = ImageFont.truetype(path, key[1], index=index)
    return _font_cache[key]


def tones(hue: float):
    def rgb(l, s):
        r, g, b = colorsys.hls_to_rgb(hue, l, s)
        return (round(r * 255), round(g * 255), round(b * 255))

    return {"bg": rgb(0.9, 0.6), "light": rgb(0.95, 0.5), "mid": rgb(0.74, 0.55),
            "dark": rgb(0.42, 0.45), "ink": rgb(0.2, 0.35)}


def draw_motif(d, motif: str, box, c, rng: random.Random):
    x0, y0, x1, y1 = [v * S for v in box]
    w, h = x1 - x0, y1 - y0
    cx, cy = x0 + w / 2, y0 + h / 2
    if motif == "planet":
        r = min(w, h) * 0.3
        d.ellipse([cx - r * 1.9, cy - r * 0.45, cx + r * 1.9, cy + r * 0.45], outline=c["dark"], width=3 * S)
        d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=c["mid"])
        d.chord([cx - r * 1.9, cy - r * 0.45, cx + r * 1.9, cy + r * 0.45], 0, 180, outline=c["dark"], width=3 * S)
        for _ in range(6):
            sx, sy = x0 + rng.random() * w, y0 + rng.random() * h * 0.35
            sr = (1.5 + rng.random() * 2) * S
            d.ellipse([sx - sr, sy - sr, sx + sr, sy + sr], fill=c["light"])
    elif motif == "waves":
        import math

        for k, col in enumerate([c["light"], c["mid"], c["dark"]]):
            top = y0 + h * (0.35 + k * 0.2)
            pts = [(x0 + i * w / 40, top + math.sin(i / 40 * math.pi * 3 + k) * 7 * S) for i in range(41)]
            d.polygon(pts + [(x1, y1), (x0, y1)], fill=col)
        r = 16 * S
        d.ellipse([x1 - 46 * S - r, y0 + 16 * S, x1 - 46 * S + r, y0 + 16 * S + 2 * r], fill=c["light"])
    elif motif == "dots":
        step = 22 * S
        for row in range(int(h // step) + 2):
            for col in range(int(w // step) + 2):
                px = x0 + col * step + (step / 2 if row % 2 else 0)
                py = y0 + row * step
                r = (4 + (row + col) % 3 * 2) * S
                d.ellipse([px - r, py - r, px + r, py + r], fill=c["mid"] if (row + col) % 4 else c["dark"])
    elif motif == "mountains":
        r = 18 * S
        d.ellipse([x1 - 60 * S - r, y0 + 10 * S, x1 - 60 * S + r, y0 + 10 * S + 2 * r], fill=c["light"])
        d.polygon([(x0 - 10 * S, y1), (x0 + w * 0.35, y0 + h * 0.3), (x0 + w * 0.75, y1)], fill=c["mid"])
        d.polygon([(x0 + w * 0.35, y1), (x0 + w * 0.7, y0 + h * 0.45), (x1 + 10 * S, y1)], fill=c["dark"])
        d.polygon([(x0 + w * 0.35, y0 + h * 0.3), (x0 + w * 0.29, y0 + h * 0.42), (x0 + w * 0.41, y0 + h * 0.42)],
                  fill=c["light"])
    elif motif == "cat":
        r = min(w, h) * 0.32
        hy = cy + r * 0.15
        d.polygon([(cx - r * 0.95, hy - r * 0.2), (cx - r * 0.8, hy - r * 1.25), (cx - r * 0.2, hy - r * 0.85)],
                  fill=c["dark"])
        d.polygon([(cx + r * 0.95, hy - r * 0.2), (cx + r * 0.8, hy - r * 1.25), (cx + r * 0.2, hy - r * 0.85)],
                  fill=c["dark"])
        d.ellipse([cx - r, hy - r * 0.9, cx + r, hy + r * 0.8], fill=c["dark"])
        er = r * 0.13
        for ex in (cx - r * 0.38, cx + r * 0.38):
            d.ellipse([ex - er, hy - er * 1.3, ex + er, hy + er * 1.3], fill=c["light"])
        d.polygon([(cx - r * 0.08, hy + r * 0.25), (cx + r * 0.08, hy + r * 0.25), (cx, hy + r * 0.35)],
                  fill=c["light"])
        for k in range(5):
            px, py = x0 + rng.random() * w, y0 + rng.random() * h
            pr = (2 + rng.random() * 2) * S
            d.ellipse([px - pr, py - pr, px + pr, py + pr], fill=c["mid"])
    elif motif == "flower":
        import math

        for fx, fy, fr, petal in [(cx - w * 0.18, cy + h * 0.05, 1.0, c["mid"]), (cx + w * 0.24, cy - h * 0.18, 0.6, c["dark"])]:
            r = min(w, h) * 0.13 * fr
            for k in range(6):
                a = k / 6 * 2 * math.pi
                px, py = fx + math.cos(a) * r * 1.3, fy + math.sin(a) * r * 1.3
                d.ellipse([px - r, py - r, px + r, py + r], fill=petal)
            d.ellipse([fx - r * 0.7, fy - r * 0.7, fx + r * 0.7, fy + r * 0.7], fill=c["light"])
        d.ellipse([cx + w * 0.15, cy + h * 0.18, cx + w * 0.35, cy + h * 0.36], fill=c["light"])
    elif motif == "stripes":
        band = 18 * S
        for k in range(-10, 20):
            ox = x0 + k * band * 2
            d.polygon([(ox, y1), (ox + band, y1), (ox + band + h, y0), (ox + h, y0)],
                      fill=c["mid"] if k % 3 else c["dark"])
    elif motif == "moon":
        r = min(w, h) * 0.3
        d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=c["light"])
        d.ellipse([cx - r + r * 0.55, cy - r - r * 0.2, cx + r + r * 0.55, cy + r - r * 0.2], fill=c["bg"])
        for _ in range(8):
            sx, sy = x0 + rng.random() * w, y0 + rng.random() * h
            sr = (1.5 + rng.random() * 2.5) * S
            d.polygon([(sx, sy - sr * 2), (sx + sr * 0.6, sy), (sx, sy + sr * 2), (sx - sr * 0.6, sy)], fill=c["dark"])
            d.polygon([(sx - sr * 2, sy), (sx, sy - sr * 0.6), (sx + sr * 2, sy), (sx, sy + sr * 0.6)], fill=c["dark"])
    elif motif == "grid":
        step = 16 * S
        for k in range(int(w // step) + 1):
            d.line([(x0 + k * step, y0), (x0 + k * step, y1)], fill=c["mid"], width=S)
        for k in range(int(h // step) + 1):
            d.line([(x0, y0 + k * step), (x1, y0 + k * step)], fill=c["mid"], width=S)
        for _ in range(5):
            gx = x0 + rng.randrange(int(w // step)) * step
            gy = y0 + rng.randrange(max(1, int(h // step))) * step
            d.rectangle([gx, gy, gx + step, gy + step], fill=c["dark"])
    else:  # confetti
        for _ in range(14):
            px, py = x0 + rng.random() * w, y0 + rng.random() * h
            r = (4 + rng.random() * 8) * S
            col = rng.choice([c["mid"], c["dark"], c["light"]])
            kind = rng.randrange(3)
            if kind == 0:
                d.ellipse([px - r, py - r, px + r, py + r], fill=col)
            elif kind == 1:
                d.rectangle([px - r * 0.8, py - r * 0.8, px + r * 0.8, py + r * 0.8], fill=col)
            else:
                d.polygon([(px, py - r), (px + r, py + r * 0.8), (px - r, py + r * 0.8)], fill=col)


def break_points(text: str) -> list[int]:
    """Where a two-line name reads best: at a space, after の or と, or
    before a known suffix."""
    points = [i + 1 for i, ch in enumerate(text[:-1]) if ch in " のと"]
    points += [len(text) - len(sx) for sx, _ in SUFFIXES if text.endswith(sx) and len(text) > len(sx)]
    return sorted(set(p for p in points if 0 < p < len(text)))


def fit_name(d, text: str, kind: str, width: float):
    limit = width * S
    for size in (24, 22, 20, 18, 17, 16):
        if d.textlength(text, font=font(kind, size)) <= limit:
            return size, [text]
    preferred = break_points(text)
    for size in (20, 18, 17, 16, 15, 14, 13, 12, 11):
        f = font(kind, size)
        options = []
        for p in range(1, len(text)):
            a, b = text[:p].rstrip(), text[p:].lstrip()
            if d.textlength(a, font=f) <= limit and d.textlength(b, font=f) <= limit:
                options.append((0 if p in preferred else 1, abs(len(a) - len(b)), [a, b]))
        if options:
            return size, min(options)[2]
    return 11, [text]


def render_cut(job) -> tuple[int, bytes]:
    from PIL import Image, ImageDraw

    image_id, name, pen, space, category, motif, seed = job
    rng = random.Random(seed)
    c = tones(HUES[seed % len(HUES)])
    img = Image.new("RGB", (W * S, H * S), c["bg"])
    d = ImageDraw.Draw(img)
    draw_motif(d, motif, (0, 0, W, 150), c, rng)
    # Name card.
    card = [8 * S, 138 * S, (W - 8) * S, (H - 8) * S]
    d.rounded_rectangle([card[0], card[1] + 2 * S, card[2], card[3] + 2 * S], radius=12 * S, fill=c["dark"])
    d.rounded_rectangle(card, radius=12 * S, fill=(255, 255, 255))
    kind = "mincho" if category in ("review", "original") and seed % 3 == 0 else (
        "maru" if seed % 4 == 1 else "gothic-bold")
    size, lines = fit_name(d, name, kind, W - 36)
    f = font(kind, size)
    line_h = size * 1.25
    top = 150 + (62 - line_h * len(lines)) / 2
    for i, line in enumerate(lines):
        d.text((W / 2 * S, (top + i * line_h + size / 2) * S), line, font=f, fill=c["ink"], anchor="mm")
    pf = font("gothic", 11)
    pen_text = pen
    while d.textlength(pen_text, font=pf) > (W - 40) * S and len(pen_text) > 1:
        pen_text = pen_text[:-1]
    d.line([(W / 2 - 14) * S, 221 * S, (W / 2 + 14) * S, 221 * S], fill=c["mid"], width=S)
    d.text((W / 2 * S, 234 * S), pen_text, font=pf, fill=(98, 104, 95), anchor="mm")
    # No space code on the cut: the app prints it beside every cut, and it
    # paints a favourite's colour over the cut's top-left corner.
    small = img.resize((W * OUT, H * OUT), Image.LANCZOS)
    buf = io.BytesIO()
    small.save(buf, "PNG", optimize=True)
    return image_id, buf.getvalue()


# ------------------------------------------------------------------ main ---

def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--source", required=True, type=Path, help="directory with the two demo databases")
    parser.add_argument("--out", required=True, type=Path, help="output directory (outside Git)")
    parser.add_argument("--jobs", type=int, default=4)
    parser.add_argument("--limit", type=int, default=0, help="render only this many cuts (for a quick look)")
    args = parser.parse_args()

    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    main_db, image_db = out / MAIN, out / IMAGES
    # The app accepts the folder only with a manifest: drop the old one before the databases
    # change, so that a failed or partial run cannot be launched.
    (out / "fictional-catalog.json").unlink(missing_ok=True)
    for name in (MAIN, IMAGES):
        src = args.source / name
        if src.stat().st_size < 1_000_000:
            raise SystemExit(f"{src} looks like a Git LFS pointer; run git lfs pull first")
        shutil.copyfile(src, out / name)

    rng = random.Random(SEED)
    db = sqlite3.connect(main_db)
    db.row_factory = sqlite3.Row
    # The catalog's own FTS tables use a tokenizer that only the app
    # registers, and the app never reads them (it builds its own map index).
    # Drop the triggers that keep them in sync, then the tables, so no real
    # text is left in their index pages.
    for (trigger,) in db.execute("SELECT name FROM sqlite_master WHERE type='trigger'").fetchall():
        db.execute(f'DROP TRIGGER "{trigger}"')
    fts = [r[0] for r in db.execute(
        "SELECT name FROM sqlite_master WHERE name LIKE 'ComiketCircleWCFT%' OR name LIKE 'ComiketCircleWC\\_ft%' ESCAPE '\\'")]
    db.commit()
    db.execute("PRAGMA writable_schema=ON")
    for name in fts:
        db.execute("DELETE FROM sqlite_master WHERE name=? OR tbl_name=?", (name, name))
    db.commit()
    db.execute("PRAGMA writable_schema=OFF")
    db.close()
    db = sqlite3.connect(main_db)
    db.row_factory = sqlite3.Row

    real_names = {r[0] for r in db.execute("SELECT circleName FROM ComiketCircleWC") if r[0]}
    circles = db.execute("""
        SELECT c.id, c.day, c.spaceNo, c.spaceNoSub, g.code AS genre, b.name AS block, a.simpleName AS area,
               e.WCId AS wcid
        FROM ComiketCircleWC c
        LEFT JOIN ComiketGenreWC g ON g.id = c.genreId AND g.comiketNo = c.comiketNo
        LEFT JOIN ComiketBlockWC b ON b.id = c.blockId AND b.comiketNo = c.comiketNo
        LEFT JOIN ComiketAreaWC a ON a.id = b.areaId AND a.comiketNo = c.comiketNo
        LEFT JOIN ComiketCircleExtend e ON e.id = c.id AND e.comiketNo = c.comiketNo
        ORDER BY c.id
    """).fetchall()
    names = make_names(rng, real_names, len(circles))
    # Short names go to the halls that screenshots show first: Day 1 West,
    # then Day 2 West, then the East halls.
    priority = sorted(range(len(circles)), key=lambda i: (
        {(1, "西"): 0, (2, "西"): 1, (1, "東"): 2}.get((circles[i]["day"], circles[i]["area"]), 3), rng.random()))
    name_of = {circles[i]["id"]: names[rank] for rank, i in enumerate(priority)}

    # 猫 names go to Day 1 circles near the featured ones (West あ, low numbers).
    day1_west = [c for c in circles if c["day"] == 1 and c["area"] == "西" and c["wcid"] not in FEATURED]
    search_targets = {c["id"]: s for c, s in zip(rng.sample(day1_west[:400], len(SEARCH_NAMES)), SEARCH_NAMES)}

    jobs, summary = [], {"featured": {}, "search_names": {}}
    for index, c in enumerate(circles):
        category = GENRE_CATEGORY.get(c["genre"], "fan")
        sub = "ab"[c["spaceNoSub"] or 0] if (c["spaceNoSub"] or 0) in (0, 1) else ""
        space = f"{c['area'] or ''}{c['block'] or ''}{(c['spaceNo'] or 0):02d}{sub}"
        desc, book = description(rng, category)
        pen = pen_name(rng)
        motif = rng.choice(CATEGORY_MOTIFS.get(category, MOTIFS))
        name, kana = name_of[c["id"]]
        if c["wcid"] in FEATURED:
            name, kana, pen, desc, motif = FEATURED[c["wcid"]]
            book = ""
            summary["featured"][str(c["wcid"])] = {"catalogID": c["id"], "name": name, "pen": pen, "space": space}
        elif c["id"] in search_targets:
            name, kana, motif = search_targets[c["id"]]
            summary["search_names"][name] = {"catalogID": c["id"], "space": space}
        handle = romaji(kana)[:12] or f"circle{c['id']}"
        handle = handle + rng.choice(["", "_art", "_works", "_info", "_c", str(rng.randrange(10, 99))])
        db.execute(
            """UPDATE ComiketCircleWC SET circleName=?, circleKana=?, penName=?, bookName=?, url='', mailAddr='',
               description=?, memo='', updateData='', rss='', circlems='' WHERE id=?""",
            (name, kana, pen, book, desc, c["id"]),
        )
        db.execute(
            "UPDATE ComiketCircleExtend SET twitterURL=?, pixivURL='', CirclemsPortalURL='' WHERE id=?",
            (f"https://twitter.com/{handle}", c["id"]),
        )
        jobs.append((c["id"], name, pen, space, category, motif, SEED + c["id"]))
    rename_genres(db)
    db.commit()
    db.execute("VACUUM")
    integrity = db.execute("PRAGMA integrity_check").fetchone()[0]
    db.close()
    if integrity != "ok":
        raise SystemExit(f"main integrity_check: {integrity}")

    # Cuts.
    idb = sqlite3.connect(image_db)
    image_ids = {r[0] for r in idb.execute("SELECT id FROM ComiketCircleImage")}
    todo = [j for j in jobs if j[0] in image_ids]
    if args.limit:
        todo = todo[: args.limit]
    done = 0
    with multiprocessing.Pool(args.jobs) as pool:
        for image_id, png in pool.imap_unordered(render_cut, todo, chunksize=64):
            idb.execute(
                "UPDATE ComiketCircleImage SET cutImage=?, size=?, md5=?, width=?, height=? WHERE id=?",
                (png, len(png), hashlib.md5(png).digest(), W * OUT, H * OUT, image_id),
            )
            done += 1
            if done % 2000 == 0:
                print(f"cuts: {done}/{len(todo)}", flush=True)
    idb.commit()
    if not args.limit:
        left = len(image_ids) - done
        if left:
            # Images whose circle is missing from the main database: blank them.
            idb.execute("UPDATE ComiketCircleImage SET cutImage=NULL WHERE id NOT IN (%s)" % ",".join(
                str(j[0]) for j in todo))
            idb.commit()
    idb.execute("VACUUM")
    idb.close()

    if args.limit:
        # A preview keeps most of the original cuts: never make it launchable.
        print(f"preview only (--limit {args.limit}): no fictional-catalog.json written")
        return 0
    manifest = {"mainDigest": sha256(main_db), "imageDigest": sha256(image_db)}
    (out / "fictional-catalog.json").write_text(json.dumps(manifest, indent=2) + "\n")
    (out / "summary.json").write_text(json.dumps(summary, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps(manifest))
    print(f"circles: {len(circles)}, cuts: {done}, out: {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
