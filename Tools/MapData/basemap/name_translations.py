"""The Korean and Chinese names of the base map's places, by English name.

`build_basemap.py` adds them to every `name` (cominavi/cominavi#110: in ko,
zh-Hans and zh-Hant the map and the place callout showed the English name).
A place without a row here stops the build. The terms are the app's own
(`ComiNavi/Localizable.xcstrings`): "East Hall 1" is 东1馆 / 東1館 / 동 1홀,
the Galleria is 连廊 / 連廊 / 갤러리아, a restroom is 卫生间 / 洗手間 / 화장실,
and the Chinese text keeps "Tokyo Big Sight" in Latin letters. Store and
restaurant brands keep their Latin names in Chinese. Floors are written
"2F", as the map and its level switcher write them.
"""

LANGUAGES = ("ko", "zh-Hans", "zh-Hant")


def _halls():
    rows = {}
    for en, ko, zh_hans, zh_hant, numbers in (
        ("East", "동", "东", "東", range(1, 9)),
        ("West", "서", "西", "西", range(1, 5)),
        ("South", "남", "南", "南", range(1, 5)),
    ):
        for n in numbers:
            rows[f"{en} Hall {n}"] = (f"{ko} {n}홀", f"{zh_hans}{n}馆", f"{zh_hant}{n}館")
    for n in range(1, 7):
        rows[f"E{n} anteroom"] = (f"동 {n}홀 전실", f"东{n}馆前室", f"東{n}館前室")
    return rows


# English name: (ko, zh-Hans, zh-Hant)
NAMES = {
    **_halls(),
    # Site and buildings
    "Tokyo Big Sight": ("도쿄 빅사이트", "Tokyo Big Sight", "Tokyo Big Sight"),
    "East Exhibition Halls": ("동 전시동", "东展示栋", "東展示棟"),
    "East Exhibition Halls (7–8)": ("동 전시동(동 7·8홀)", "东展示栋（东7・8馆）", "東展示棟（東7・8館）"),
    "West Exhibition Halls": ("서 전시동", "西展示栋", "西展示棟"),
    "South Exhibition Halls": ("남 전시동", "南展示栋", "南展示棟"),
    "Conference Tower": ("회의동", "会议楼", "會議樓"),
    "Conference Tower low wing (Reception Hall)": (
        "회의동 저층부(리셉션 홀)", "会议楼低层部（接待大厅）", "會議樓低層部（接待大廳）"),
    # Walkways
    "Footway": ("보행자 통로", "人行通道", "人行通道"),
    "Pedestrian crossing": ("횡단보도", "人行横道", "行人穿越道"),
    "Sidewalk": ("보도", "人行道", "人行道"),
    "Galleria": ("갤러리아", "连廊", "連廊"),
    "Connecting Bridge": ("연결 브리지", "连接桥", "連接橋"),
    "Center Promenade": ("센터 프롬나드", "中央步道", "中央步道"),
    "East Promenade": ("이스트 프롬나드", "东侧步道", "東側步道"),
    "Galleria elevator lobby (by E3, west)": (
        "갤러리아 엘리베이터 홀(동 3홀 서쪽)", "连廊电梯厅（东3馆西侧）", "連廊電梯廳（東3館西側）"),
    "Lobby to the East Hall underground parking": (
        "동 주차장 방면 엘리베이터 홀", "通往东停车场的电梯厅", "通往東停車場的電梯廳"),
    "Entrance Hall": ("입구 홀", "入口大厅", "入口大廳"),
    "Entrance Plaza": ("입구 플라자", "入口广场", "入口廣場"),
    "Event Plaza": ("이벤트 플라자", "活动广场", "活動廣場"),
    "South Concourse": ("남 콘코스", "南大厅", "南大廳"),
    "S1 entrance lobby, 2F": ("남 1홀 입구 로비(2F)", "南1馆入口门厅（2F）", "南1館入口門廳（2F）"),
    "S2 entrance lobby, 2F": ("남 2홀 입구 로비(2F)", "南2馆入口门厅（2F）", "南2館入口門廳（2F）"),
    "S3 entrance lobby, 4F": ("남 3홀 입구 로비(4F)", "南3馆入口门厅（4F）", "南3館入口門廳（4F）"),
    "S4 entrance lobby, 4F": ("남 4홀 입구 로비(4F)", "南4馆入口门厅（4F）", "南4館入口門廳（4F）"),
    "South Halls 2F passage": ("남 전시동 2F 통로", "南展示栋2F通道", "南展示棟2F通道"),
    "South Halls 4F passage": ("남 전시동 4F 통로", "南展示栋4F通道", "南展示棟4F通道"),
    "Deck to Tokyo Big Sight Station (U11)": (
        "도쿄 빅사이트역 연결 데크(U11)", "通往 Tokyo Big Sight 站的平台（U11）", "通往 Tokyo Big Sight 站的平台（U11）"),
    "Atrium": ("아트리움", "中庭", "中庭"),
    "Atrium, 4F": ("아트리움(4F)", "中庭（4F）", "中庭（4F）"),
    "Conference Tower 1F east forecourt": ("회의동 1F 동쪽 앞뜰", "会议楼1F东侧前庭", "會議樓1F東側前庭"),
    "Conference Tower 1F foyer": ("회의동 1F 로비", "会议楼1F门厅", "會議樓1F門廳"),
    "Entrance Hall bridge 1F lobby": ("입구 홀 연결교 1F 로비", "入口大厅连接桥1F门厅", "入口大廳連接橋1F門廳"),
    "Entrance Hall bridge 1F corridor": ("입구 홀 연결교 1F 통로", "入口大厅连接桥1F通道", "入口大廳連接橋1F通道"),
    "Waterside walk by the West Halls, 1F": ("서 전시동 동쪽 보도(1F)", "西展示栋东侧步道（1F）", "西展示棟東側步道（1F）"),
    "Link Space": ("링크 스페이스", "连接空间", "連接空間"),
    "Rooftop Exhibition Area": ("옥상 전시장", "屋顶展示场", "屋頂展示場"),
    "Corridor to S3/S4": ("남 3·4홀 연결 통로", "南3・4馆连接通道", "南3・4館連接通道"),
    "Yagura Bridge": ("야구라 다리", "Yagura 桥", "Yagura 橋"),
    "Walk north of the East Halls": ("동 전시동 북쪽 통로", "东展示栋北侧通道", "東展示棟北側通道"),
    "Walk west of the East Halls": ("동 전시동 서쪽 통로", "东展示栋西侧通道", "東展示棟西側通道"),
    "Walk between the East Halls and E7-E8": ("동 7·8홀 서쪽 통로", "东7・8馆西侧通道", "東7・8館西側通道"),
    "Walk outside E4-E6": ("동 4~6홀 바깥쪽 통로", "东4〜6馆外侧通道", "東4〜6館外側通道"),
    "Walk north of E7": ("동 7홀 북쪽 통로", "东7馆北侧通道", "東7館北側通道"),
    "Walk along the East parking lot": ("동 주차장 서쪽 통로", "东停车场西侧通道", "東停車場西側通道"),
    "Walk across the north of the East parking lot": ("동 주차장 북쪽 통로", "东停车场北侧通道", "東停車場北側通道"),
    # Restrooms
    "Restrooms (men and women)": ("화장실(남녀)", "卫生间（男・女）", "洗手間（男・女）"),
    "Restrooms (men)": ("화장실(남성)", "卫生间（男）", "洗手間（男）"),
    "Restrooms (women)": ("화장실(여성)", "卫生间（女）", "洗手間（女）"),
    "Accessible restroom": ("장애인 화장실", "无障碍卫生间", "無障礙廁所"),
    "Restrooms (garden)": ("화장실(정원)", "卫生间（庭园）", "洗手間（庭園）"),
    "Accessible restroom (garden)": ("장애인 화장실(정원)", "无障碍卫生间（庭园）", "無障礙廁所（庭園）"),
    # Shops and food
    "Lawson (Entrance Hall)": ("로손(입구 홀)", "Lawson（入口大厅）", "Lawson（入口大廳）"),
    "Lawson (South Halls)": ("로손(남관)", "Lawson（南馆）", "Lawson（南館）"),
    "FamilyMart (Galleria)": ("패밀리마트(갤러리아)", "FamilyMart（连廊）", "FamilyMart（連廊）"),
    "7-Eleven": ("세븐-일레븐", "7-Eleven", "7-Eleven"),
    "Tully's Coffee": ("털리스 커피", "Tully's Coffee", "Tully's Coffee"),
    "PRONTO": ("프론토", "PRONTO", "PRONTO"),
    "Eat iT! (food court)": ("Eat iT!(푸드코트)", "Eat iT!（美食广场）", "Eat iT!（美食廣場）"),
    "Cafeteria Mermaid": ("카페테리아 머메이드", "Cafeteria Mermaid", "Cafeteria Mermaid"),
    "Starbucks Coffee": ("스타벅스 커피", "Starbucks Coffee", "Starbucks Coffee"),
    "Hibiya Matsumotoro": ("히비야 마쓰모토로", "日比谷松本楼", "日比谷松本樓"),
    "Tokyo Bay Kitchen": ("도쿄 베이 키친", "Tokyo Bay Kitchen", "Tokyo Bay Kitchen"),
    "Royal Cafeteria": ("로열 카페테리아", "Royal Cafeteria", "Royal Cafeteria"),
    "Tsukiji Shokudo Genchan": ("쓰키지 식당 겐짱", "筑地食堂 Genchan", "築地食堂 Genchan"),
    "Udon & Omusubi Daikichi": ("우동과 오무스비 다이키치", "乌冬与饭团 大吉", "烏龍麵與飯糰 大吉"),
    "C&C Curry Shop Dining": ("C&C 카레 숍 다이닝", "C&C Curry Shop Dining", "C&C Curry Shop Dining"),
    # Services
    "ATM": ("ATM", "ATM", "ATM"),
    "Information": ("종합 안내소", "综合咨询处", "綜合諮詢處"),
    "Information (East Halls; open for some events)": (
        "동 전시동 안내소(일부 행사 시 운영)", "东展示栋咨询处（部分活动开放）", "東展示棟諮詢處（部分活動開放）"),
    "First aid room (East)": ("구호실(동)", "救护室（东）", "急救室（東）"),
    "First aid room (West)": ("구호실(서)", "救护室（西）", "急救室（西）"),
    "Visitor & Business Center (luggage storage, parcel delivery)": (
        "비지터 & 비즈니스 센터(짐 보관, 택배)", "访客及商务中心（行李寄存、快递）", "訪客暨商務中心（行李寄放、宅配）"),
    "Smoking area (Galleria, E3 end)": ("흡연구역(갤러리아, 동 3홀 쪽)", "吸烟区（连廊，东3馆一侧）", "吸菸區（連廊，東3館一側）"),
    "Smoking area (Galleria, Connecting Bridge end)": (
        "흡연구역(갤러리아, 연결 브리지 쪽)", "吸烟区（连廊，连接桥一侧）", "吸菸區（連廊，連接橋一側）"),
    "Smoking area (walkway to the Entrance Hall)": (
        "흡연구역(입구 홀 방면 통로)", "吸烟区（通往入口大厅的通道）", "吸菸區（通往入口大廳的通道）"),
    "Smoking area (East, by E8)": ("흡연구역(동, 동 8홀 옆)", "吸烟区（东，东8馆旁）", "吸菸區（東，東8館旁）"),
    "Smoking area (West Atrium)": ("흡연구역(서쪽 아트리움)", "吸烟区（西中庭）", "吸菸區（西中庭）"),
    "Smoking area (Conference Tower)": ("흡연구역(회의동)", "吸烟区（会议楼）", "吸菸區（會議樓）"),
    "Smoking area (Rooftop)": ("흡연구역(옥상)", "吸烟区（屋顶）", "吸菸區（屋頂）"),
    # Stations
    "Tokyo Big Sight Station (Yurikamome)": (
        "도쿄 빅사이트역(유리카모메)", "Tokyo Big Sight 站（百合海鸥线）", "Tokyo Big Sight 站（百合海鷗線）"),
    "Kokusai-tenjijo Station (Rinkai Line)": ("국제전시장역(린카이선)", "国际展示场站（临海线）", "國際展示場站（臨海線）"),
    "Ariake Station (Yurikamome)": ("아리아케역(유리카모메)", "有明站（百合海鸥线）", "有明站（百合海鷗線）"),
    # Stairs, escalators and elevators
    "Galleria escalators": ("갤러리아 에스컬레이터", "连廊自动扶梯", "連廊電扶梯"),
    "Galleria stairs": ("갤러리아 계단", "连廊楼梯", "連廊樓梯"),
    "Galleria elevator (by E3)": ("갤러리아 엘리베이터(동 3홀)", "连廊电梯（东3馆）", "連廊電梯（東3館）"),
    "Galleria elevator (by E3, west)": ("갤러리아 엘리베이터(동 3홀 서쪽)", "连廊电梯（东3馆西侧）", "連廊電梯（東3館西側）"),
    "Galleria elevator (by E4)": ("갤러리아 엘리베이터(동 4홀)", "连廊电梯（东4馆）", "連廊電梯（東4館）"),
    "Elevator toward the East Hall underground parking": (
        "동 주차장 방면 엘리베이터", "通往东停车场的电梯", "通往東停車場的電梯"),
    "S1 entrance escalators": ("남 1홀 입구 에스컬레이터", "南1馆入口自动扶梯", "南1館入口電扶梯"),
    "S1 entrance stairs": ("남 1홀 입구 계단", "南1馆入口楼梯", "南1館入口樓梯"),
    "S2 entrance escalators": ("남 2홀 입구 에스컬레이터", "南2馆入口自动扶梯", "南2館入口電扶梯"),
    "S2 entrance stairs": ("남 2홀 입구 계단", "南2馆入口楼梯", "南2館入口樓梯"),
    "Atrium escalator": ("아트리움 에스컬레이터", "中庭自动扶梯", "中庭電扶梯"),
    "Atrium elevator": ("아트리움 엘리베이터", "中庭电梯", "中庭電梯"),
    "Atrium south stairs": ("아트리움 남쪽 계단", "中庭南侧楼梯", "中庭南側樓梯"),
    "Atrium south escalator": ("아트리움 남쪽 에스컬레이터", "中庭南侧自动扶梯", "中庭南側電扶梯"),
    "2F passage stairs by the West Halls": ("2F 통로 계단(서 전시동)", "2F通道楼梯（西展示栋）", "2F通道樓梯（西展示棟）"),
    "2F passage stairs by the Event Plaza": (
        "2F 통로 계단(이벤트 플라자 쪽)", "2F通道楼梯（活动广场一侧）", "2F通道樓梯（活動廣場一側）"),
    "2F passage elevator by the Event Plaza": (
        "2F 통로 엘리베이터(이벤트 플라자 쪽)", "2F通道电梯（活动广场一侧）", "2F通道電梯（活動廣場一側）"),
    "Entrance Plaza escalator": ("입구 플라자 에스컬레이터", "入口广场自动扶梯", "入口廣場電扶梯"),
    "Conference Tower elevators": ("회의동 엘리베이터", "会议楼电梯", "會議樓電梯"),
    "Entrance Hall stairs": ("입구 홀 계단", "入口大厅楼梯", "入口大廳樓梯"),
    "Entrance Hall elevator": ("입구 홀 엘리베이터", "入口大厅电梯", "入口大廳電梯"),
    "Yagura Bridge north stairs": ("야구라 다리 북쪽 계단", "Yagura 桥北侧楼梯", "Yagura 橋北側樓梯"),
}


def translated(name):
    """`name` ({"ja", "en"}) with its ko, zh-Hans and zh-Hant text added."""
    row = NAMES.get(name["en"])
    if row is None:
        raise SystemExit(f"name_translations.py has no ko/zh-Hans/zh-Hant for {name['en']!r}: add a row")
    return {**name, **dict(zip(LANGUAGES, row))}
