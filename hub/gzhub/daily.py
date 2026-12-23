"""Today's word: one Five Letters word a day for the whole household.

Every GZreader on the hub that asks gets the same word for the day (the owner, 2026-12-16: "a new mode for five
words to have a word set from the hub daily for all users to play"), and says how it went: the guesses it took, or
that the word wasn't found. Everyone sees who has played today and in how many guesses; nobody is sent anyone's
guesses.

- The day is the hub's own (its clock and time zone): it changes at the hub's midnight.
- The word is the hub's choice: the words below (the Kindle's own list of everyday words:
  plugins/gzreader.koplugin/gzreader_wordguess.lua, the same ones) in an order of this hub's own, a word a day, so
  none comes again until all have. The order is from a key the hub makes once (hub_settings: daily_key) and tells
  nobody: another hub has another order, and tomorrow's word can't be worked out from today's.
- A result is one per person per day, for today or yesterday (a game finished after midnight still counts): the
  first one stands.

Nothing here is written to the hub's log.
"""

import datetime
import hashlib
import random
import secrets
import time

GAME = "wordguess"
TRIES = 6
KEEP_DAYS = 400  # results older than this are forgotten

WORDS = """
ABOUT ABOVE ACTOR ADULT AFTER AGAIN AGREE AHEAD ALARM ALBUM ALIVE ALLOW ALONE ALONG AMONG ANGLE ANGRY APPLE APRON ARROW
ASIDE AWAKE AWARD BADGE BAKER BASIC BASIN BEACH BEARD BEGIN BELOW BENCH BERRY BIRTH BLACK BLADE BLANK BLAZE BLEND BLOCK
BLOOM BOARD BOAST BONUS BOOTH BRAIN BRAND BRAVE BREAD BREAK BRICK BRIDE BRIEF BRING BROAD BROOK BROOM BROWN BRUSH BUILD
BUNCH CABIN CABLE CANDY CARRY CATCH CAUSE CHAIN CHAIR CHALK CHARM CHART CHASE CHEAP CHECK CHEEK CHEER CHESS CHEST CHIEF
CHILD CHOIR CIVIC CLAIM CLASS CLEAN CLEAR CLERK CLIFF CLIMB CLOCK CLOSE CLOTH CLOUD COACH COAST COLOR COUCH COUNT COURT
COVER CRAFT CRANE CREAM CREEK CRISP CROSS CROWD CROWN CRUMB CURVE DAILY DAIRY DANCE DEPTH DIARY DOUBT DOUGH DOZEN DRAFT
DRAIN DRAMA DREAM DRESS DRINK DRIVE EAGER EAGLE EARLY EARTH EIGHT ELBOW EMPTY ENJOY ENTER EQUAL EVENT EVERY EXACT EXTRA
FAINT FAITH FANCY FEAST FENCE FERRY FIELD FIFTY FINAL FIRST FLAME FLASH FLOAT FLOOD FLOOR FLOUR FOCUS FORCE FORTY FRAME
FRESH FRONT FROST FRUIT FUNNY GIANT GLASS GLOBE GLOVE GRACE GRADE GRAIN GRAND GRAPE GRASS GREAT GREEN GREET GROUP GUARD
GUESS GUEST GUIDE HABIT HAPPY HEART HEAVY HEDGE HELLO HONEY HORSE HOTEL HOUSE HUMAN HUMOR IDEAL IMAGE INDEX INNER IVORY
JELLY JEWEL JOINT JUDGE JUICE KNIFE KNOCK LABEL LARGE LATER LAUGH LAYER LEARN LEAST LEAVE LEMON LEVEL LIGHT LIMIT LINEN
LOCAL LUCKY LUNCH MAGIC MAJOR MAPLE MARCH MATCH MAYBE MEDAL METAL MIGHT MINOR MODEL MONEY MONTH MORAL MOTOR MOUNT MOUSE
MOUTH MOVIE MUSIC NERVE NEVER NIGHT NOBLE NOISE NORTH NOVEL NURSE OCEAN OFFER OFTEN OLIVE ONION ORDER OTHER OUTER OWNER
PAINT PANEL PAPER PARTY PASTA PATCH PAUSE PEACE PEACH PEARL PEDAL PHONE PHOTO PIANO PIECE PILOT PLACE PLAIN PLANE PLANT
PLATE POINT POUND POWER PRESS PRICE PRIDE PRINT PRIZE PROOF PROUD QUEEN QUICK QUIET QUILT RADIO RAISE RANGE REACH READY
RIGHT RIVER ROAST ROBIN ROUND ROUTE ROYAL RULER SALAD SAUCE SCALE SCARF SCENE SCORE SENSE SERVE SEVEN SHADE SHAKE SHAPE
SHARE SHARP SHEEP SHEET SHELF SHELL SHINE SHIRT SHORE SHORT SIGHT SKILL SLEEP SLICE SLIDE SMALL SMART SMILE SMOKE SNACK
SOLID SOUND SOUTH SPACE SPARE SPEAK SPEED SPELL SPEND SPICE SPOON SPORT STAGE STAIR STAMP STAND START STATE STEAM STEEL
STICK STILL STONE STORE STORM STORY STOVE STRAW STUDY STYLE SUGAR SUNNY SWEET SWING TABLE TASTE TEACH THANK THEME THICK
THING THINK THIRD THREE THROW THUMB TIGER TIGHT TIRED TITLE TOAST TODAY TOOTH TOPIC TOTAL TOUCH TOWEL TOWER TRACK TRADE
TRAIL TRAIN TREAT TRICK TRUCK TRUST TRUTH TULIP TWICE UNCLE UNDER UNION UNTIL UPPER USUAL VALUE VIDEO VISIT VOICE WAGON
WASTE WATCH WATER WHEAT WHEEL WHERE WHITE WHOLE WOMAN WORLD WORRY WORTH WRITE WRONG YOUNG YOUTH ZEBRA
""".split()


class Daily:
    def __init__(self, db):
        self.db = db
        self._order = None

    @staticmethod
    def day(now=None):
        """The hub's day, "2026-12-16"."""
        return time.strftime("%Y-%m-%d", time.localtime(now if now is not None else time.time()))

    @staticmethod
    def day_before(day):
        return (datetime.date.fromisoformat(day) - datetime.timedelta(days=1)).isoformat()

    def key(self):
        row = self.db.one("SELECT value FROM hub_settings WHERE key = 'daily_key'")
        if row:
            return row["value"]
        self.db.run("INSERT OR IGNORE INTO hub_settings (key, value) VALUES ('daily_key', ?)", (secrets.token_hex(16),))
        return self.db.one("SELECT value FROM hub_settings WHERE key = 'daily_key'")["value"]

    def order(self):
        """The words in this hub's order."""
        if self._order is None:
            words = sorted(set(WORDS))
            random.Random(int(hashlib.sha256(("gzhub daily:" + self.key()).encode()).hexdigest(), 16)).shuffle(words)
            self._order = words
        return self._order

    def word(self, day):
        """The word of `day` ("YYYY-MM-DD")."""
        order = self.order()
        return order[datetime.date.fromisoformat(day).toordinal() % len(order)]

    def results(self, day):
        """Who has played `day`'s word: [{id, name, tries, won}], the fewest guesses first, then who finished first."""
        rows = self.db.all("SELECT r.user_id AS id, r.tries, r.won, COALESCE(NULLIF(u.display_name, ''), u.username) AS name FROM daily_results r "
                           "JOIN users u ON u.id = r.user_id WHERE r.game = ? AND r.day = ? ORDER BY r.won DESC, r.tries, r.at, r.user_id", (GAME, day))
        return [{"id": row["id"], "name": row["name"], "tries": row["tries"], "won": bool(row["won"])} for row in rows]

    def today(self, now=None):
        """What a Kindle is sent: the day, its word, the guesses it gives, and who has played."""
        day = self.day(now)
        return {"game": GAME, "day": day, "word": self.word(day), "tries": TRIES, "results": self.results(day)}

    def put(self, user_id, day, tries, won, now=None):
        """`user_id`'s result for `day`: (results, None), or (None, why): "bad_request", "wrong_day"."""
        now = now if now is not None else time.time()
        today = self.day(now)
        if not isinstance(day, str) or not isinstance(won, bool) or isinstance(tries, bool) or not isinstance(tries, int) or not 1 <= tries <= TRIES:
            return None, "bad_request"
        if day not in (today, self.day_before(today)):
            return None, "wrong_day"
        self.db.run("INSERT OR IGNORE INTO daily_results (game, day, user_id, tries, won, at) VALUES (?, ?, ?, ?, ?, ?)",
                    (GAME, day, user_id, tries, 1 if won else 0, int(now)))
        self.db.run("DELETE FROM daily_results WHERE at < ?", (int(now) - KEEP_DAYS * 86400,))
        return self.results(day), None
