#!/usr/bin/env python3
"""Write formal Chinese movie.nfo metadata for Jellyfin test fixtures.

Updates existing movie directories under tool/jellyfin-test/media/Movies/
without renaming directories or video files, and leaves Sakuga Track Probe
untouched for automated track-probe tests.
"""

from __future__ import annotations

import argparse
import json
import time
import xml.etree.ElementTree as ET
from pathlib import Path
from typing import Any

from setup import ROOT, STATE, api, authenticate, save

MOVIES: dict[str, dict[str, Any]] = {
    "Big Buck Bunny (2008)": {
        "title": "大雄兔",
        "originaltitle": "Big Buck Bunny",
        "year": 2008,
        "premiered": "2008-04-10",
        "rating": 6.5,
        "mpaa": "G",
        "genres": ["动画", "喜剧", "家庭"],
        "country": "荷兰",
        "studio": "Blender Foundation",
        "directors": ["萨沙·戈德格布尔"],
        "actors": [],
        "plot": (
            "三只顽劣的森林恶霸残忍地欺负并害死了温和巨兔心爱的蝴蝶。"
            "为了给朋友讨回公道，这只看似憨厚的兔子决定用机智的陷阱给它们好好上一课。"
        ),
        "tmdb": "10378",
        "imdb": "tt1254207",
    },
    "Sakuga Sample 01 - Dawn Relay (2016)": {
        "title": "千与千寻",
        "originaltitle": "千と千尋の神隠し",
        "year": 2001,
        "premiered": "2001-07-20",
        "rating": 8.5,
        "mpaa": "PG",
        "genres": ["动画", "家庭", "奇幻"],
        "country": "日本",
        "studio": "吉卜力工作室",
        "directors": ["宫崎骏"],
        "actors": [
            ("柊瑠美", "荻野千寻"),
            ("入野自由", "白龙"),
            ("夏木真理", "汤婆婆 / 钱婆婆"),
            ("菅原文太", "锅炉爷爷"),
        ],
        "plot": (
            "十岁的少女千寻随父母搬家途中误入一座神秘荒废的小镇，父母因贪吃变成了猪。"
            "在神秘少年白龙的帮助下，千寻进入汤婆婆掌管的油屋工作，在光怪陆离的神灵世界中"
            "历经磨砺，寻找找回名字与拯救父母的方法。"
        ),
        "tmdb": "129",
        "imdb": "tt0245429",
    },
    "Sakuga Sample 02 - Neon Harbor (2017)": {
        "title": "你的名字。",
        "originaltitle": "君の名は。",
        "year": 2016,
        "premiered": "2016-08-26",
        "rating": 8.5,
        "mpaa": "PG",
        "genres": ["动画", "爱情", "剧情"],
        "country": "日本",
        "studio": "CoMix Wave Films",
        "directors": ["新海诚"],
        "actors": [
            ("神木隆之介", "立花泷"),
            ("上白石萌音", "宫水三叶"),
            ("长泽雅美", "奥寺美纪"),
            ("成田凌", "敕使河原克彦"),
        ],
        "plot": (
            "生活在东京的高中男生立花泷与身处深山小镇的少女宫水三叶，在梦中频繁互换身体，"
            "通过留言与日记逐渐走进彼此的生活。当互换突然中断，泷踏上寻找三叶的旅程，"
            "却发现两人之间隔着一段意想不到的时空与即将降临的彗星灾变。"
        ),
        "tmdb": "372058",
        "imdb": "tt5311514",
    },
    "Sakuga Sample 03 - Orbit Nine (2018)": {
        "title": "机器人总动员",
        "originaltitle": "WALL·E",
        "year": 2008,
        "premiered": "2008-06-27",
        "rating": 8.1,
        "mpaa": "G",
        "genres": ["动画", "家庭", "科幻"],
        "country": "美国",
        "studio": "皮克斯动画工作室",
        "directors": ["安德鲁·斯坦顿"],
        "actors": [
            ("本·贝尔特", "瓦力"),
            ("艾丽莎·奈特", "伊娃"),
            ("杰夫·格尔林", "麦奎舰长"),
            ("佛莱德·威拉特", "谢尔比·福斯莱特"),
        ],
        "plot": (
            "公元2805年，地球已被垃圾覆盖，人类早已移居太空。孤独的垃圾清理机器人瓦力在"
            "日复一日的清理工作中逐渐萌生情感。直到探测机器人伊娃降临地球并带走一株绿色"
            "幼苗，瓦力义无反顾追随她飞向宇宙，意外改变全人类的命运。"
        ),
        "tmdb": "10681",
        "imdb": "tt0910970",
    },
    "Sakuga Sample 04 - Paper Moons (2019)": {
        "title": "蜘蛛侠：平行宇宙",
        "originaltitle": "Spider-Man: Into the Spider-Verse",
        "year": 2018,
        "premiered": "2018-12-14",
        "rating": 8.4,
        "mpaa": "PG",
        "genres": ["动作", "冒险", "动画", "科幻"],
        "country": "美国",
        "studio": "索尼动画",
        "directors": ["鲍勃·佩尔西凯蒂", "彼得·拉姆齐", "罗德尼·罗斯曼"],
        "actors": [
            ("沙梅克·摩尔", "迈尔斯·莫拉莱斯"),
            ("杰克·约翰逊", "彼得·B·帕克"),
            ("海莉·斯坦菲尔德", "格温·史黛西"),
            ("马赫沙拉·阿里", "亚伦·戴维斯"),
        ],
        "plot": (
            "布鲁克林少年迈尔斯在被放射性蜘蛛咬伤后获得了超能力。金并启动对撞机撕裂了多元"
            "宇宙，来自不同次元的蜘蛛侠齐聚纽约。在颓废导师彼得·B·帕克与格温等伙伴的指引下，"
            "迈尔斯必须完成属于自己的信仰之跃，阻止世界崩塌。"
        ),
        "tmdb": "324857",
        "imdb": "tt4633694",
    },
    "Sakuga Sample 05 - Rain Atlas (2020)": {
        "title": "寻梦环游记",
        "originaltitle": "Coco",
        "year": 2017,
        "premiered": "2017-11-22",
        "rating": 8.2,
        "mpaa": "PG",
        "genres": ["家庭", "动画", "音乐", "奇幻"],
        "country": "美国",
        "studio": "皮克斯动画工作室",
        "directors": ["李·昂克里奇", "阿德里安·莫利纳"],
        "actors": [
            ("安东尼·冈萨雷斯", "米格"),
            ("盖尔·加西亚·贝纳尔", "埃克托"),
            ("本杰明·布拉特", "德拉库斯"),
            ("阿兰娜·乌巴赫", "伊梅尔达太奶奶"),
        ],
        "plot": (
            "热爱音乐的墨西哥男孩米格出生在世代禁止音乐的制鞋家族。亡灵节当晚，他因触碰偶像"
            "歌神的吉他意外闯入绚丽夺目的亡灵之地。为了在日出前返回人间，米格与落魄亡灵埃克托"
            "结伴而行，逐步揭开尘封多年的家族往事。"
        ),
        "tmdb": "354912",
        "imdb": "tt2380307",
    },
    "Sakuga Sample 06 - Glass Forest (2021)": {
        "title": "幽灵公主",
        "originaltitle": "もののけ姫",
        "year": 1997,
        "premiered": "1997-07-12",
        "rating": 8.3,
        "mpaa": "PG-13",
        "genres": ["冒险", "奇幻", "动画"],
        "country": "日本",
        "studio": "吉卜力工作室",
        "directors": ["宫崎骏"],
        "actors": [
            ("松田洋治", "阿席达卡"),
            ("石田百合子", "珊"),
            ("田中裕子", "黑帽大人"),
            ("美轮明宏", "莫娜"),
        ],
        "plot": (
            "虾夷族少年阿席达卡为保护村庄击杀邪魔神，却因此染上致命诅咒。他踏上西行之路寻找"
            "解咒之法，卷入了炼铁城主黑帽大人与森林众神之间的激烈冲突，并在其中结识了由白狼"
            "抚养长大的少女珊。"
        ),
        "tmdb": "128",
        "imdb": "tt0119698",
    },
    "Sakuga Sample 07 - Afterglow (2022)": {
        "title": "盗梦空间",
        "originaltitle": "Inception",
        "year": 2010,
        "premiered": "2010-07-16",
        "rating": 8.4,
        "mpaa": "PG-13",
        "genres": ["动作", "科幻", "冒险"],
        "country": "美国",
        "studio": "华纳兄弟",
        "directors": ["克里斯托弗·诺兰"],
        "actors": [
            ("莱昂纳多·迪卡普里奥", "多姆·柯布"),
            ("约瑟夫·高登-莱维特", "亚瑟"),
            ("艾利奥特·佩吉", "阿里阿德涅"),
            ("汤姆·哈迪", "伊姆斯"),
        ],
        "plot": (
            "经验老道的盗梦者柯布擅长潜入他人潜意识窃取机密，却因背负罪名无法回到孩子身边。"
            "为了换取回家机会，他接下了一项看似不可能的任务——不是窃取想法，而是带领团队深入"
            "多层梦境，在目标人物的潜意识中植入一个全新的念头。"
        ),
        "tmdb": "27205",
        "imdb": "tt1375666",
    },
    "Sakuga Sample 08 - Quiet Frame (2023)": {
        "title": "星际穿越",
        "originaltitle": "Interstellar",
        "year": 2014,
        "premiered": "2014-11-07",
        "rating": 8.4,
        "mpaa": "PG-13",
        "genres": ["冒险", "剧情", "科幻"],
        "country": "美国",
        "studio": "派拉蒙影业",
        "directors": ["克里斯托弗·诺兰"],
        "actors": [
            ("马修·麦康纳", "库珀"),
            ("安妮·海瑟薇", "布兰德"),
            ("杰西卡·查斯坦", "墨菲"),
            ("迈克尔·凯恩", "布兰德教授"),
        ],
        "plot": (
            "近未来的地球黄沙漫天、农作物濒临绝收。前宇航员库珀在女儿墨菲房间发现神秘引力"
            "坐标，由此加入美国宇航局的秘密计划，穿越土星附近的虫洞前往遥远星系，为全人类"
            "寻找新的宜居家园。"
        ),
        "tmdb": "157336",
        "imdb": "tt0816692",
    },
    "Sakuga Sample 09 - Blue Meridian (2024)": {
        "title": "沙丘",
        "originaltitle": "Dune",
        "year": 2021,
        "premiered": "2021-10-22",
        "rating": 7.8,
        "mpaa": "PG-13",
        "genres": ["科幻", "冒险"],
        "country": "美国",
        "studio": "传奇影业",
        "directors": ["丹尼斯·维伦纽瓦"],
        "actors": [
            ("提莫西·查拉梅", "保罗·厄崔迪"),
            ("丽贝卡·弗格森", "杰西卡夫人"),
            ("奥斯卡·伊萨克", "雷托公爵"),
            ("赞达亚", "契妮"),
        ],
        "plot": (
            "天赋异禀的贵族少年保罗·厄崔迪随家族奉命接管宇宙中最凶险却盛产珍贵香料的沙漠"
            "星球厄拉科斯。在各方势力的暗流涌动与背叛中，保罗被迫逃入广袤沙海，直面自己的"
            "恐惧与关乎星际未来的宿命。"
        ),
        "tmdb": "438631",
        "imdb": "tt1160419",
    },
    "Sakuga Sample 10 - Copper Signal (2025)": {
        "title": "触不可及",
        "originaltitle": "Intouchables",
        "year": 2011,
        "premiered": "2011-11-02",
        "rating": 8.3,
        "mpaa": "R",
        "genres": ["剧情", "喜剧"],
        "country": "法国",
        "studio": "Quad Productions",
        "directors": ["奥利维埃·纳卡什", "埃里克·托莱达诺"],
        "actors": [
            ("弗朗索瓦·克鲁塞", "菲利普"),
            ("奥玛·希", "德里斯"),
            ("安娜·勒尼", "伊冯娜"),
            ("奥德雷·弗勒罗", "玛嘉丽"),
        ],
        "plot": (
            "因跳伞事故高位截瘫的巴黎富豪菲利普需要聘请一名全职护工。在众多严谨的应聘者中，"
            "他意外选中了毫无护理经验、刚出狱的郊区青年德里斯。两个截然不同世界的灵魂在碰撞"
            "与幽默中建立起跨越阶层的真挚友谊。"
        ),
        "tmdb": "77338",
        "imdb": "tt1675434",
    },
    "Sakuga Sample 11 - Midnight Transit (2026)": {
        "title": "指环王：王者无敌",
        "originaltitle": "The Lord of the Rings: The Return of the King",
        "year": 2003,
        "premiered": "2003-12-17",
        "rating": 8.5,
        "mpaa": "PG-13",
        "genres": ["冒险", "奇幻", "动作"],
        "country": "新西兰",
        "studio": "新线影业",
        "directors": ["彼得·杰克逊"],
        "actors": [
            ("伊利亚·伍德", "佛罗多·巴金斯"),
            ("维果·莫滕森", "阿拉贡"),
            ("伊恩·麦克莱恩", "甘道夫"),
            ("西恩·奥斯汀", "山姆"),
        ],
        "plot": (
            "魔戒圣战迎来最终决战。阿拉贡与甘道夫率领中土联军集结米那斯提力斯，以血肉之躯"
            "牵制索伦的魔多大军；与此同时，佛罗多与山姆忍受着魔戒愈发沉重的侵蚀，艰难迈向"
            "末日火山，试图彻底销毁至尊魔戒。"
        ),
        "tmdb": "122",
        "imdb": "tt0167260",
    },
    "Sakuga Sample 12 - Final Beacon (2027)": {
        "title": "玩具总动员",
        "originaltitle": "Toy Story",
        "year": 1995,
        "premiered": "1995-11-22",
        "rating": 8.0,
        "mpaa": "G",
        "genres": ["动画", "冒险", "家庭", "喜剧"],
        "country": "美国",
        "studio": "皮克斯动画工作室",
        "directors": ["约翰·拉塞特"],
        "actors": [
            ("汤姆·汉克斯", "胡迪"),
            ("蒂姆·艾伦", "巴斯光年"),
            ("唐·里克斯", "蛋头先生"),
            ("吉姆·瓦尼", "弹簧狗"),
        ],
        "plot": (
            "小男孩安迪的房间里，每当人类离开，玩具们便会活过来。牛仔警长胡迪一直是安迪最爱"
            "的玩具，直到新来的太空骑警巴斯光年抢走了风头。在一次意外流落屋外的冒险中，这对"
            "欢喜冤家必须放下成见，携手寻找回家的路。"
        ),
        "tmdb": "862",
        "imdb": "tt0114709",
    },
}


def build_movie_nfo(meta: dict[str, Any]) -> str:
    root = ET.Element("movie")

    def add(tag: str, text: str) -> None:
        el = ET.SubElement(root, tag)
        el.text = text

    add("title", meta["title"])
    add("originaltitle", meta["originaltitle"])
    add("year", str(meta["year"]))
    add("premiered", meta["premiered"])
    add("plot", meta["plot"])
    add("mpaa", meta["mpaa"])
    add("rating", f"{meta['rating']:.1f}")
    for genre in meta["genres"]:
        add("genre", genre)
    add("country", meta["country"])
    add("studio", meta["studio"])
    for director in meta["directors"]:
        add("director", director)
    for order, (name, role) in enumerate(meta["actors"]):
        actor = ET.SubElement(root, "actor")
        ET.SubElement(actor, "name").text = name
        ET.SubElement(actor, "role").text = role
        ET.SubElement(actor, "order").text = str(order)
    tmdb = ET.SubElement(root, "uniqueid", {"type": "tmdb", "default": "true"})
    tmdb.text = meta["tmdb"]
    imdb = ET.SubElement(root, "uniqueid", {"type": "imdb"})
    imdb.text = meta["imdb"]

    ET.indent(root, space="  ")
    return '<?xml version="1.0" encoding="utf-8"?>\n' + ET.tostring(
        root, encoding="unicode"
    ) + "\n"


def refresh_jellyfin() -> int:
    if not STATE.is_file():
        print(f"Skipping Jellyfin refresh: {STATE} not found")
        return 0
    state = json.loads(STATE.read_text(encoding="utf-8"))
    admin = state["admin"]
    viewer = state["viewer"]
    authenticate(admin)
    authenticate(viewer)
    save(state)
    admin_token = admin["accessToken"]
    admin_uid = admin["userId"]
    items = api(
        "GET",
        f"/Users/{viewer['userId']}/Items?recursive=true&includeItemTypes=Movie&fields=Path",
        token=viewer["accessToken"],
    )["Items"]
    refreshed = 0
    for item in items:
        item_path = item.get("Path") or ""
        folder = Path(item_path).parent.name
        meta = MOVIES.get(folder)
        if meta is None:
            continue
        item_id = item["Id"]
        full = api("GET", f"/Users/{admin_uid}/Items/{item_id}", token=admin_token)
        full.update(
            {
                "Name": meta["title"],
                "OriginalTitle": meta["originaltitle"],
                "ForcedSortName": "",
                "Overview": meta["plot"],
                "ProductionYear": meta["year"],
                "PremiereDate": f"{meta['premiered']}T00:00:00.0000000Z",
                "CommunityRating": meta["rating"],
                "OfficialRating": meta["mpaa"],
                "Genres": meta["genres"],
                "Tags": [],
                "Studios": [{"Name": meta["studio"]}],
                "ProviderIds": {"Tmdb": meta["tmdb"], "Imdb": meta["imdb"]},
                "People": [
                    {"Name": name, "Role": "", "Type": "Director"}
                    for name in meta["directors"]
                ]
                + [
                    {"Name": name, "Role": role, "Type": "Actor"}
                    for name, role in meta["actors"]
                ],
                "LockData": False,
                "LockedFields": [],
            }
        )
        api("POST", f"/Items/{item_id}", body=full, token=admin_token)
        refreshed += 1
    return refreshed


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--media",
        type=Path,
        default=ROOT / "media",
        help="Jellyfin fixture media directory (default: tool/jellyfin-test/media)",
    )
    parser.add_argument(
        "--no-refresh",
        action="store_true",
        help="Only write movie.nfo files without calling the Jellyfin API",
    )
    args = parser.parse_args()

    movies_dir = args.media / "Movies"
    written = 0
    for folder, meta in MOVIES.items():
        target_dir = movies_dir / folder
        if not target_dir.is_dir():
            continue
        nfo_path = target_dir / "movie.nfo"
        nfo_path.write_text(build_movie_nfo(meta), encoding="utf-8")
        written += 1
        print(f"Updated {nfo_path.relative_to(ROOT)} -> {meta['title']} ({meta['year']})")

    print(f"Wrote {written} movie.nfo files.")

    if not args.no_refresh:
        count = refresh_jellyfin()
        if count:
            time.sleep(2)
            print(f"Triggered Jellyfin metadata refresh for {count} movies.")


if __name__ == "__main__":
    main()
