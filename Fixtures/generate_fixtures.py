#!/usr/bin/env python3
"""Generate synthetic test fixtures for Glade.

All content is invented. All strings are plain ASCII so that Python string
indices equal UTF-16 offsets. Run with:  python3 -I generate_fixtures.py
Outputs are written next to this script; reruns are byte-for-byte stable.
"""
import json
import os
import re
import uuid

HERE = os.path.dirname(os.path.abspath(__file__))
NS = uuid.UUID("6f1c2b0e-8d3a-4c5e-9b7a-1e2d3c4b5a69")


def uid(key):
    return str(uuid.uuid5(NS, key))


def write_json(rel, obj):
    path = os.path.join(HERE, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        json.dump(obj, f, indent=2, ensure_ascii=True)
        f.write("\n")


def is_ascii(s):
    return all(32 <= ord(c) < 127 for c in s)


# ---------------------------------------------------------------------------
# Codes
# ---------------------------------------------------------------------------
CODES = [
    # key, name, definition, revision
    ("AIT", "AI trust",
     "Statements about how far the participant or their students rely on or believe the output of AI tools.", 0),
    ("TIA", "Trust in AI",
     "Expressions of confidence or doubt in the correctness of AI-generated answers, code, or explanations.", 0),
    ("WRK", "Workarounds",
     "Ways instructors or students get around limitations of software or tools, such as missing features, size caps, "
     "or timeouts. Excludes ways of getting around institutional policy, which belong under Policy friction.", 1),
    ("POL", "Policy friction",
     "Tension between teaching goals and institutional, departmental, or legal rules, including rules about AI use and data access.", 0),
    ("ANX", "Student anxiety",
     "Student fear, avoidance, or stress related to statistics, math, or working with data.", 0),
    ("CLN", "Data cleaning burden",
     "Time and effort spent preparing, recoding, or fixing data before analysis can begin.", 0),
    ("PEER", "Peer learning",
     "Students learning from or explaining material to one another.", 0),
    ("ASM", "Assessment design",
     "Instructor decisions about the format and structure of graded assessments. Excludes routine grading logistics.", 1),
    ("TOOL", "Tool choice",
     "Which software or platforms are used for analysis and why they were chosen.", 0),
    ("TIME", "Time pressure",
     "Limits on instructor or student time that shape what can be taught or practiced.", 0),
    ("REP", "Reproducibility",
     "Practices that make an analysis repeatable, such as scripts, rerunnable notebooks, or documented steps.", 0),
    ("SUP", "Institutional support",
     "Help, resources, or guidance provided (or not provided) by the institution, IT, or teaching centers.", 0),
    ("ETH", "Ethics of data",
     "Concerns about privacy, consent, harm, or representation in the data students analyze.", 0),
    ("VIS", "Visualization",
     "Use of plots and charts for exploring, checking, or communicating data.", 0),
    ("PREP", "Prior preparation",
     "The math or statistics background students bring into the course.", 0),
    ("GAP", "Curriculum gaps",
     "Missing content or sequencing problems in the curriculum that affect data teaching.", 0),
    ("FDB", "Feedback loops",
     "How instructors give feedback on student work or gather feedback from students.", 0),
    ("REAL", "Real-world relevance",
     "Connections between course data work and practical, civic, or professional settings.", 0),
    ("MOT", "Motivation",
     "Student interest, engagement, or drive to learn quantitative material.", 0),
    ("COL", "Collaboration",
     "Instructors working with colleagues or teaching assistants on course design or delivery.", 0),
]

OLD_DEFS = {
    "WRK": "Ways instructors or students get around limits imposed by software, tools, or institutional policy.",
    "ASM": "Any mention of how students are graded or evaluated.",
}

CODE_BY_KEY = {k: (n, d, r) for k, n, d, r in CODES}

# ---------------------------------------------------------------------------
# Transcripts
# Each transcript: list of (question, answer). Answer = dict with
#   s: list of (sentence, "coder:KEY ...")  -- coder is a or b
#   x: optional list of (span, coder, KEY) where span is (i, j) sentence range
#      inclusive or a substring that occurs exactly once in the turn text.
# ---------------------------------------------------------------------------
T1 = [
    ("Thanks for joining. To start, can you describe the course you teach that involves quantitative data?",
     {"s": [
         ("I teach an introductory research methods course for sociology majors, mostly second-years.", ""),
         ("About half the term is spent on survey data, so they are running crosstabs and simple regressions by week six.", ""),
         ("Most of them arrive having avoided math since high school, and you can see it on the first day.", "a:PREP b:ANX"),
         ("Some students literally tell me they chose sociology to get away from numbers.", ""),
     ]}),
    ("How do students respond when they first encounter the statistics part of the course?",
     {"s": [
         ("There is a lot of fear, honestly.", "a:ANX"),
         ("I had one student who would freeze every time a p-value came up on the screen, and she told me later she nearly dropped the major over it.", "b:ANX"),
         ("What helps is pairing them up so the nervous ones can talk through output with someone before they have to say anything to me.", "a:PEER"),
         ("By the midterm the panic usually turns into something more like grudging curiosity.", "a:MOT"),
     ],
      "x": [((1, 2), "b", "PEER")]}),
    ("What software do you use, and how has that worked out?",
     {"s": [
         ("We are officially an SPSS department because that is what the university licenses.", "a:TOOL"),
         ("The problem is the student license only runs on the lab machines, so anyone working from home is stuck.", "a:TOOL"),
         ("So I started exporting everything to CSV and showing them how to do the same analysis in a free spreadsheet program.", "a:WRK b:WRK"),
         ("It is clunkier, but at least they can practice at midnight when they actually do their homework.", "a:WRK"),
     ],
      "x": [((1, 2), "b", "POL")]}),
    ("Where do AI tools come into this, if at all?",
     {"s": [
         ("They came in whether I wanted them to or not.", ""),
         ("Last year I noticed students pasting regression output into a chatbot and asking it what the coefficients meant.", "a:TOOL"),
         ("Sometimes the explanation was perfectly good, and sometimes it confidently described a negative relationship as positive.", "a:AIT a:TIA b:AIT"),
         ("So I do not trust it for interpretation, but I have stopped pretending they will not use it.", "a:AIT b:TIA"),
     ]}),
    ("How do you handle that in your course policies?",
     {"s": [
         ("This is where it gets messy.", ""),
         ("The university policy says each instructor sets their own rules, but the academic integrity office still treats any AI use as suspicious unless it is documented.", "a:POL b:POL"),
         ("So I tell students to keep a short log of what they asked the tool and paste it at the end of the assignment.", "a:WRK"),
         ("It is a bit of a hack, but it protects them if someone from [ORGANIZATION_1] ever asks questions.", "a:WRK"),
     ],
      "x": [((1, 2), "b", "POL")]}),
    ("Can you say more about data cleaning in your course?",
     {"s": [
         ("Cleaning is where the semester goes to die.", "b:CLN"),
         ("The survey data we use from [ORGANIZATION_2] has inconsistent missing value codes, so a 99 sometimes means refused and sometimes means an actual answer.", "a:CLN"),
         ("Students spend more time recoding variables than they do interpreting anything.", "a:CLN b:TIME"),
         ("I think that is actually realistic, but it eats the time I wanted for theory.", "a:TIME"),
     ]}),
    ("Have AI tools helped with cleaning at all?",
     {"s": [
         ("A little.", ""),
         ("I have shown them how to ask a chatbot for the syntax to recode a variable, and that part is usually fine.", "a:TOOL"),
         ("But I always make them check the frequency table before and after, because I have seen it silently drop cases.", "a:AIT b:REP"),
         ("Trust but verify is basically the whole lesson.", "a:AIT a:TIA"),
     ]}),
    ("How do you assess whether students understand the material?",
     {"s": [
         ("I moved away from timed exams two years ago.", "a:ASM"),
         ("Now they do a short data memo where they pick a question, run the analysis, and explain it in plain language to an imagined city council member.", "a:ASM b:REAL"),
         ("The plain language part is the hardest for them, and it is also the part AI is worst at faking well.", "b:AIT"),
         ("I can usually tell when the explanation does not match their own output.", "a:ASM"),
     ]}),
    ("What kind of support do you get from your institution for this?",
     {"s": [
         ("Not much, to be honest.", ""),
         ("There is a teaching center, but their AI workshops are aimed at writing courses and never mention data.", "a:SUP b:GAP"),
         ("I ended up building my own short guide and sharing it with [PERSON_1] and another colleague in the department.", "a:COL b:COL"),
     ]}),
    ("Do you think about ethics when students work with real data?",
     {"s": [
         ("More than I used to.", ""),
         ("We had a dataset with small counts in some rural tracts, and a student realized you could almost identify individual households.", "a:ETH"),
         ("That turned into one of the best discussions of the term about who gets counted and who gets exposed.", "a:ETH"),
         ("I also tell them not to upload any of the course data to an outside chatbot, because the data use agreement does not allow it.", "a:ETH b:POL"),
     ]}),
    ("Is there anything else you want to add?",
     {"s": [
         ("Just that the students are more capable than they think.", "a:MOT"),
         ("If I can get them past the fear in the first three weeks, most of them end up enjoying it.", "b:MOT"),
         ("I would like the university to treat this as a teaching problem and not only as a cheating problem.", "a:POL b:SUP"),
     ],
      "x": [("most of them end up enjoying it", "a", "MOT")]}),
]

T2 = [
    ("Could you start by telling me about your teaching context?",
     {"s": [
         ("I teach the second-semester biology lab at a community college, and every lab now has a data analysis component.", ""),
         ("Most of my students work at least twenty hours a week, so anything we do has to fit inside the lab period.", "a:TIME"),
         ("Many of them have not taken statistics yet, which means I am teaching the t-test in the same breath as pipetting.", "a:PREP b:GAP"),
     ]}),
    ("What tools do your students use for analysis?",
     {"s": [
         ("We switched from Excel to R three years ago, mostly because I wanted the analyses to be repeatable.", "a:TOOL b:REP"),
         ("The first two weeks are rough, because they have never seen a command line and the error messages are written for programmers.", "a:ANX"),
         ("Once they get a script working, though, they can rerun the whole analysis when they fix a typo in the data, and that is when it clicks.", "b:REP"),
     ]}),
    ("What limits have you run into with the software or platforms?",
     {"s": [
         ("The learning management system caps uploads at ten megabytes, and our plate reader exports are bigger than that.", "a:TOOL"),
         ("So I split the files by plate and have students upload them in pieces, then a short script stitches them back together.", "a:WRK b:WRK"),
         ("The browser version of R that the college pays for also times out after an hour, so they save their workspace every twenty minutes like it is an old video game.", "a:WRK"),
     ],
      "x": [("then a short script stitches them back together", "b", "REP")]}),
    ("How do students use AI tools in your labs?",
     {"s": [
         ("Almost all of them use a chatbot to write R code at this point.", "a:TOOL"),
         ("The code usually runs, which is the dangerous part, because running is not the same as being right.", "a:AIT a:TIA b:TIA"),
         ("I have seen it pick a paired test for independent samples, and the students had no reason to question it.", "a:AIT b:PREP"),
         ("So now part of the lab grade is a short paragraph defending why the test fits the design.", "a:ASM b:ASM"),
     ]}),
    ("Do you trust these tools yourself?",
     {"s": [
         ("For boilerplate, yes.", ""),
         ("I use it to draft plotting code all the time, and then I fix the axis labels and colors myself.", "a:VIS b:VIS"),
         ("For anything involving a statistical decision, I would rather the students struggle a bit and make the decision themselves.", "a:AIT b:TIA"),
     ]}),
    ("Are there any college policies that affect how you teach this?",
     {"s": [
         ("The biggest one is that all quizzes have to go through the lockdown browser, and the lockdown browser blocks R entirely.", "b:POL"),
         ("So for any quiz that needs analysis, I give them the output as a screenshot and ask them to interpret it instead of producing it.", "a:WRK b:ASM"),
         ("It works, but it means I can never assess whether they can actually run the analysis under quiz conditions.", "a:ASM"),
     ],
      "x": [((1, 2), "b", "POL")]}),
    ("How do you handle messy data in the lab?",
     {"s": [
         ("Lab data is messy in a different way than survey data, because the mess is usually our own fault.", "a:CLN"),
         ("Someone mislabels a tube, someone types 0.5 as 5, and suddenly the treatment group looks miraculous.", "a:CLN"),
         ("I actually leave a few of those errors in the shared dataset on purpose so they learn to plot before they test.", "a:CLN b:VIS"),
         ("Spotting an impossible value on a boxplot teaches more than any lecture I could give.", "a:VIS"),
     ]}),
    ("How do students work together on analysis?",
     {"s": [
         ("Lab groups share one script, which forces conversations I could never schedule.", "a:PEER"),
         ("The student who is good at R ends up teaching the others, and sometimes that student is the one who struggled most in lecture.", "a:PEER"),
         ("I try to rotate who types so the same person is not always driving.", "b:PEER"),
     ]}),
    ("How do you give feedback on their analyses?",
     {"s": [
         ("I comment directly in their scripts, which is slow but very specific.", "a:FDB"),
         ("Lately I have been letting them ask a chatbot to explain an error first and then bring me whatever it could not solve.", "a:FDB"),
         ("That cut my office hour queue in half, though I worry some of them are now accepting explanations they do not understand.", "a:TIME b:AIT"),
     ],
      "x": [("I worry some of them are now accepting explanations they do not understand", "a", "AIT")]}),
    ("What about support from the college?",
     {"s": [
         ("Our IT department is great about keeping the lab machines updated.", "a:SUP"),
         ("But when I asked for a local install of R on the testing center computers, I was told it was a security risk and the request would need a committee review.", "a:POL b:SUP"),
         ("I have been waiting three semesters.", ""),
         ("In the meantime I bring a box of old laptops from [ORGANIZATION_1] that I set up myself.", "a:WRK b:WRK"),
     ]}),
    ("How do you see the role of AI in your course going forward?",
     {"s": [
         ("I think it will be like the calculator.", ""),
         ("Students will use it for the mechanical parts, and my job will shift toward teaching them when to be suspicious.", "a:AIT b:TIA"),
         ("That is honestly a more interesting job, but nobody has given us time to redesign the labs around it.", "a:TIME"),
     ]}),
    ("Anything else you'd like to share?",
     {"s": [
         ("Only that the students who were most afraid of data at the start often end up being the most careful analysts.", "a:ANX b:MOT"),
         ("Fear makes them check their work.", ""),
         ("I wish I could bottle that without the fear part.", ""),
     ]}),
]

T3 = [
    ("Can you describe your course and students?",
     {"s": [
         ("I teach a large introductory data course for public policy students, around two hundred people with six teaching assistants.", ""),
         ("Many of them want to work in government or nonprofits, so I lean heavily on real public datasets.", "a:REAL"),
         ("The range of preparation is enormous; some have taken calculus and some have not taken math since tenth grade.", "a:PREP b:PREP"),
     ]}),
    ("What tools do you use?",
     {"s": [
         ("We use Python in hosted notebooks, which solves the installation problem but creates new ones.", "b:TOOL"),
         ("The hosted service limits memory, so the full census extract will not load.", "a:TOOL"),
         ("My workaround is to pre-sample the data down to a manageable size and be very upfront with students that the numbers are approximate.", "a:WRK b:WRK"),
         ("Some students find that frustrating, because they want the real number.", "a:REAL"),
     ],
      "x": [("be very upfront with students that the numbers are approximate", "b", "REP")]}),
    ("What is your department's stance on AI tools?",
     {"s": [
         ("Officially, the department banned generative AI in all introductory courses last fall.", "a:POL"),
         ("In practice that is unenforceable, and it puts the TAs in the position of guessing who used it.", "a:POL"),
         ("So in my section I allow AI for debugging code as long as students cite it, and I frame that as part of the debugging tool rather than as writing help.", "a:WRK b:POL"),
         ("Technically that keeps me inside the rule, but I would not want to defend it in front of the curriculum committee.", ""),
     ]}),
    ("How do students feel about the statistics content?",
     {"s": [
         ("A lot of them are anxious, and the anxiety shows up as avoidance.", "a:ANX"),
         ("They will not come to office hours until the night before the problem set is due.", "a:ANX b:TIME"),
         ("I started posting short anonymous polls where they can say what confuses them, and the responses are much more honest than anything they say in lecture.", "a:FDB b:FDB"),
         ("Seeing that forty other people are confused by standard errors seems to calm them down.", "a:ANX"),
     ]}),
    ("Do you trust AI output for your own work?",
     {"s": [
         ("I am cautious.", "b:TIA"),
         ("When I tested a chatbot on our problem sets, it got the code right most of the time but explained confidence intervals incorrectly almost every time.", "a:AIT a:TIA b:AIT"),
         ("That gap between correct code and wrong interpretation is exactly what I want students to notice.", "a:AIT"),
     ]}),
    ("How do you handle reproducibility?",
     {"s": [
         ("Every problem set has to run from top to bottom in a fresh notebook, or it does not get graded.", "a:REP b:ASM"),
         ("That one rule catches more problems than anything else, including students who pasted in AI code they never ran.", "a:REP"),
         ("It also annoys the students enormously for the first month.", ""),
     ]}),
    ("What does data cleaning look like in your course?",
     {"s": [
         ("We spend a full week on cleaning, and I tell them it is the most realistic week of the course.", "a:CLN b:REAL"),
         ("Public data from [ORGANIZATION_2] comes with footnotes, merged cells, and suppressed values marked with asterisks.", "b:CLN"),
         ("The notebook cannot read the original spreadsheet format directly, so we convert it by hand first, which takes a whole lab session.", "a:WRK b:CLN"),
         ("Students are always surprised that the cleaning code is longer than the analysis code.", ""),
     ]}),
    ("How do your TAs fit into this?",
     {"s": [
         ("The TAs are the real teachers in a course this size.", "a:COL"),
         ("We meet weekly to go over common mistakes, and they flag patterns I would never see from the lectern.", "a:COL b:FDB"),
         ("When the department ban came down, the TAs were the ones who had to answer student questions about it, and they were not given any guidance.", "a:POL b:SUP"),
         ("I wrote a one-page FAQ for them myself so they would at least be consistent.", "a:WRK"),
     ]}),
    ("Have you changed how you assess students?",
     {"s": [
         ("Yes, I added short oral check-ins where a student walks a TA through their own notebook for five minutes.", "a:ASM"),
         ("It is impossible to fake understanding of code you did not write when someone asks why you dropped those rows.", "a:ASM"),
         ("The check-ins take a lot of TA time, but the department has agreed to count them toward their hours.", "a:TIME b:SUP"),
     ]}),
    ("Is there anything we haven't covered?",
     {"s": [
         ("I think about data ethics a lot more since we started using neighborhood level data from [PLACE_1].", "a:ETH"),
         ("A student once pointed out that our eviction dataset was a list of real families having the worst month of their lives.", "b:ETH"),
         ("We now spend part of the first week talking about what it means to analyze people who never agreed to be studied.", "a:ETH b:GAP"),
         ("That conversation did more for their motivation than any tool ever has.", "a:MOT"),
     ]}),
]

TRANSCRIPTS = [("Interview 1", T1), ("Interview 2", T2), ("Interview 3", T3)]

# Notes: (transcript index, answer index, sentence index, coder, body, expect_uncoded)
NOTES = [
    (0, 0, 1, "a", "context only; probably no code needed", True),
    (2, 5, 2, "b", "possible Student anxiety or Motivation? discuss", True),
    (0, 3, 2, "a", "ambivalent; revisit after interview 3", False),
    (0, 4, 2, "b", "workaround or policy friction? check revised definition", False),
    (1, 3, 1, "a", "strong quote for trust theme", False),
    (1, 9, 1, "b", "long wait reads as policy friction, not support", False),
    (2, 2, 2, "a", "policy workaround; may fall outside Workarounds after revision", False),
    (2, 9, 1, "b", "good illustrative quote for ethics section", False),
]


def build_project():
    codes = []
    code_ids = {}
    for key, name, definition, rev in CODES:
        cid = uid("code:" + name)
        code_ids[key] = cid
        codes.append({"id": cid, "name": name, "definition": definition, "definitionRevision": rev})

    changes = []
    for key, name, definition, rev in CODES:
        if rev == 1:
            changes.append({
                "id": uid("change:%s:1" % name),
                "kind": "redefine",
                "codeID": code_ids[key],
                "revision": 1,
                "oldDefinition": OLD_DEFS[key],
                "newDefinition": definition,
                "authorCoderID": "coder-a",
            })

    transcripts = []
    codings = []
    notes = []
    sentence_spans = {}  # (ti, ai) -> list of (start, end)
    answer_turn = {}  # (ti, ai) -> (turn id, text)

    for ti, (title, qa) in enumerate(TRANSCRIPTS):
        tid = uid("transcript:%d" % ti)
        turns = []
        for ai, (question, answer) in enumerate(qa):
            # interviewer turn
            idx = len(turns)
            turns.append({"id": uid("turn:%d:%d" % (ti, idx)), "index": idx,
                          "speakerRole": "interviewer", "speakerLabel": "Interviewer",
                          "text": question})
            # interviewee turn
            idx = len(turns)
            turn_id = uid("turn:%d:%d" % (ti, idx))
            sents = [s for s, _ in answer["s"]]
            text = " ".join(sents)
            spans = []
            pos = 0
            for s in sents:
                spans.append((pos, pos + len(s)))
                pos += len(s) + 1
            sentence_spans[(ti, ai)] = spans
            answer_turn[(ti, ai)] = (turn_id, text)
            turns.append({"id": turn_id, "index": idx,
                          "speakerRole": "interviewee", "speakerLabel": "Participant 1",
                          "text": text})

            specs = []
            for si, (_, tags) in enumerate(answer["s"]):
                for tok in tags.split():
                    coder, key = tok.split(":")
                    specs.append((spans[si], coder, key))
            for span, coder, key in answer.get("x", []):
                if isinstance(span, tuple):
                    rng = (spans[span[0]][0], spans[span[1]][1])
                else:
                    assert text.count(span) == 1, span
                    st = text.index(span)
                    rng = (st, st + len(span))
                specs.append((rng, coder, key))

            for (st, en), coder, key in specs:
                coder_id = "coder-" + coder
                rev = CODE_BY_KEY[key][2]
                seen = 0 if key == "WRK" else rev
                codings.append({
                    "id": uid("coding:%s:%s:%s:%d:%d" % (turn_id, coder_id, key, st, en)),
                    "turnID": turn_id,
                    "codeID": code_ids[key],
                    "coderID": coder_id,
                    "startOffset": st,
                    "endOffset": en,
                    "seenRevision": seen,
                })
        transcripts.append({"id": tid, "title": title, "turns": turns})

    note_meta = []
    for ti, ai, si, coder, body, expect_uncoded in NOTES:
        turn_id, text = answer_turn[(ti, ai)]
        st, en = sentence_spans[(ti, ai)][si]
        nid = uid("note:%s:%d:%d:%s" % (turn_id, st, en, coder))
        notes.append({"id": nid, "turnID": turn_id, "startOffset": st, "endOffset": en,
                      "body": body, "authorCoderID": "coder-" + coder})
        note_meta.append(expect_uncoded)

    project = {
        "project": {"name": "Teaching with Data (sample)", "modelPolicy": "onDeviceOnly"},
        "codes": codes,
        "changes": changes,
        "transcripts": transcripts,
        "codings": codings,
        "notes": notes,
    }
    return project, note_meta, code_ids


def overlaps(a, b):
    return a["startOffset"] < b["endOffset"] and b["startOffset"] < a["endOffset"]


def validate_project(p, note_meta, code_ids):
    stats = {}
    assert list(p.keys()) == ["project", "codes", "changes", "transcripts", "codings", "notes"]
    assert p["project"] == {"name": "Teaching with Data (sample)", "modelPolicy": "onDeviceOnly"}

    # codes
    codes = p["codes"]
    assert len(codes) == 20
    names = [c["name"] for c in codes]
    assert len(set(names)) == 20
    for req in ["AI trust", "Trust in AI", "Workarounds", "Policy friction", "Student anxiety", "Data cleaning burden"]:
        assert req in names, req
    by_id = {c["id"]: c for c in codes}
    assert len(by_id) == 20
    rev1 = [c for c in codes if c["definitionRevision"] == 1]
    assert len(rev1) == 2 and any(c["name"] == "Workarounds" for c in rev1)
    assert all(c["definitionRevision"] in (0, 1) for c in codes)
    for c in codes:
        assert set(c.keys()) == {"id", "name", "definition", "definitionRevision"}
        assert is_ascii(c["name"]) and is_ascii(c["definition"])

    # changes
    assert len(p["changes"]) == len(rev1)
    for ch in p["changes"]:
        assert set(ch.keys()) == {"id", "kind", "codeID", "revision", "oldDefinition", "newDefinition", "authorCoderID"}
        c = by_id[ch["codeID"]]
        assert ch["kind"] == "redefine" and ch["revision"] == 1 == c["definitionRevision"]
        assert ch["newDefinition"] == c["definition"] and ch["oldDefinition"] != c["definition"]
        assert ch["authorCoderID"] == "coder-a"
    wrk_change = [ch for ch in p["changes"] if ch["codeID"] == code_ids["WRK"]][0]
    assert "policy" in wrk_change["oldDefinition"].lower()

    # transcripts
    assert len(p["transcripts"]) == 3
    turns_by_id = {}
    total_turns = 0
    for t in p["transcripts"]:
        assert set(t.keys()) == {"id", "title", "turns"}
        assert 18 <= len(t["turns"]) <= 26, len(t["turns"])
        total_turns += len(t["turns"])
        for i, turn in enumerate(t["turns"]):
            assert turn["index"] == i
            exp_role = "interviewer" if i % 2 == 0 else "interviewee"
            assert turn["speakerRole"] == exp_role
            assert turn["speakerLabel"] == ("Interviewer" if exp_role == "interviewer" else "Participant 1")
            assert is_ascii(turn["text"]), turn["text"]
            assert turn["text"] == turn["text"].strip()
            assert turn["id"] not in turns_by_id
            turns_by_id[turn["id"]] = turn
    stats["turns"] = total_turns
    for _, qa in TRANSCRIPTS:
        for _, ans in qa:
            assert 2 <= len(ans["s"]) <= 5

    # codings
    cods = p["codings"]
    assert 140 <= len(cods) <= 160, len(cods)
    ids = [c["id"] for c in cods]
    assert len(set(ids)) == len(ids)
    for c in cods:
        assert set(c.keys()) == {"id", "turnID", "codeID", "coderID", "startOffset", "endOffset", "seenRevision"}
        turn = turns_by_id[c["turnID"]]
        assert turn["speakerRole"] == "interviewee"
        assert c["coderID"] in ("coder-a", "coder-b")
        text = turn["text"]
        s, e = c["startOffset"], c["endOffset"]
        assert 0 <= s < e <= len(text)
        seg = text[s:e]
        assert seg == seg.strip() and seg
        assert s == 0 or text[s - 1] == " "
        assert seg[-1] in ".?!" or e == len(text) or text[e] in ".,;"
        code = by_id[c["codeID"]]
        if code["name"] == "Workarounds":
            assert c["seenRevision"] == 0
        else:
            assert c["seenRevision"] == code["definitionRevision"]
    assert {c["coderID"] for c in cods} == {"coder-a", "coder-b"}

    # (a) overlap disagreements
    dis = []
    for x in cods:
        for y in cods:
            if (x["turnID"] == y["turnID"] and x["coderID"] == "coder-a" and y["coderID"] == "coder-b"
                    and x["codeID"] != y["codeID"] and overlaps(x, y)):
                dis.append((x, y))
    assert len(dis) >= 8
    partial = [d for d in dis if (d[0]["startOffset"], d[0]["endOffset"]) != (d[1]["startOffset"], d[1]["endOffset"])]
    assert len(partial) >= 4
    wrk_pol = [d for d in dis if {d[0]["codeID"], d[1]["codeID"]} == {code_ids["WRK"], code_ids["POL"]}]
    assert len(wrk_pol) >= 1
    stats["overlap_disagreements"] = len(dis)
    stats["overlap_disagreements_partial"] = len(partial)

    # (b) same coder, AI trust + Trust in AI on identical range
    keyset = {}
    for c in cods:
        keyset.setdefault((c["turnID"], c["coderID"], c["startOffset"], c["endOffset"]), set()).add(c["codeID"])
    dup = [k for k, v in keyset.items() if {code_ids["AIT"], code_ids["TIA"]} <= v]
    assert len(dup) >= 3
    stats["ai_trust_dupes"] = len(dup)

    # (c) Workarounds
    wrk = [c for c in cods if c["codeID"] == code_ids["WRK"]]
    assert len(wrk) >= 12
    stats["workarounds"] = len(wrk)

    # every code used at least twice (several passages)
    for key in code_ids:
        assert sum(1 for c in cods if c["codeID"] == code_ids[key]) >= 3, key

    # notes
    notes = p["notes"]
    assert 6 <= len(notes) <= 10
    assert {n["authorCoderID"] for n in notes} == {"coder-a", "coder-b"}
    assert len({n["id"] for n in notes}) == len(notes)
    uncoded = 0
    for n, expect_uncoded in zip(notes, note_meta):
        assert set(n.keys()) == {"id", "turnID", "startOffset", "endOffset", "body", "authorCoderID"}
        turn = turns_by_id[n["turnID"]]
        assert turn["speakerRole"] == "interviewee"
        assert 0 <= n["startOffset"] < n["endOffset"] <= len(turn["text"])
        seg = turn["text"][n["startOffset"]:n["endOffset"]]
        assert seg == seg.strip()
        hits = [c for c in cods if c["turnID"] == n["turnID"] and overlaps(c, n)]
        if expect_uncoded:
            assert not hits
            uncoded += 1
        else:
            assert hits
    assert uncoded == 2
    stats["notes"] = len(notes)
    stats["codings"] = len(cods)
    return stats


# ---------------------------------------------------------------------------
# Planted identifiers (raw, not anonymized)
# ---------------------------------------------------------------------------
P = "person"
PL = "place"
O = "organization"
OT = "other"
D = "direct"
I = "indirect"

PLANTED = [
    ["My name is ", ("Maria Delgado", P, D), " and I have taught statistics at ", ("Lakeview Community College", O, D),
     " for nine years. Most of my students commute from ", ("Fresno", PL, D), "."],
    ["You can reach me at ", ("j.okafor@lakeview-cc.example.edu", OT, D),
     " if you need the syllabus. I am usually in the office on Tuesdays and Thursdays."],
    [("I'm 34", OT, D), ", so I remember being terrified of statistics myself. That memory shapes how I run the first week."],
    ["Being ", ("the only statistics lecturer at a tribal college", OT, I),
     ", I end up teaching every quantitative course we offer. There is nobody to split the load with."],
    ["Our whole lab moved online after ", ("the 2019 lab fire in our building", OT, I),
     ". We lost two years of student data that semester. Some of it we never recovered."],
    ["I talked it over with ", ("my sister, who chairs the department", P, I),
     ", and she agreed to let me pilot the new assignment. It went better than either of us expected."],
    ["The AI policy changed on ", ("March 3, 2021", OT, D),
     ", right in the middle of the term. Students had to resubmit everything through the new portal."],
    ["Call the department office at ", ("(805) 555-0142", OT, D), " and ask for ", ("Kevin Tran", P, D),
     ". He handles all the software licenses for ", ("Ridgeline State University", O, D), "."],
    ["When I was at ", ("Bellhaven College", O, D), " in ", ("Duluth", PL, D),
     ", we had no budget for software at all. We did everything in free spreadsheets."],
    ["I coordinate ", ("the only nursing statistics course offered in the county", OT, I),
     ". If something goes wrong, every nursing student in the region feels it."],
    ["My co-instructor ", ("Priya Raman", P, D),
     " built the dataset from hospital discharge records. We checked it with ",
     ("the privacy officer, who is also my former advisor", P, I), " before using it."],
    ["I grew up ", ("in the trailer park behind the old cannery on Route 9", PL, I),
     ", so I bring that into how I talk about poverty data. Students know where I am coming from."],
    ["The data came from ", ("the Westbrook County Health Survey", O, D),
     ". We got access through a contact at ", ("Marlow University", O, D), "."],
    ["I was ", ("the instructor who won the teaching award the year the dean resigned", OT, I),
     ". People still bring it up at meetings. It makes me a little self-conscious about trying new things."],
    ["After my daughter was born on ", ("June 14, 2020", OT, D),
     ", I moved everything to recorded lectures. I never moved back."],
    ["Send questions to ", ("tbaptiste@corriganstate.example.edu", OT, D), " or text me at ", ("(612) 555-0187", OT, D),
     ". I answer much faster by text."],
    ["We run our labs out of ", ("the converted grain elevator on the north side of campus", PL, I),
     ". It is freezing in winter and the wifi is terrible."],
    ["My husband, ", ("Tomas Reyes", P, D),
     ", also teaches here, so we compare notes on student anxiety at dinner. He sees the same patterns in chemistry."],
    ["I am ", ("the department's first and only Deaf faculty member", OT, I),
     ", and I caption all my own videos. The automatic captioning still mangles statistical terms."],
    [("I'm 52", OT, D), " and I have been teaching in ", ("Bakersfield", PL, D),
     " since the late nineties. I have seen three different stats packages come and go."],
]


def build_planted():
    out = []
    for segs in PLANTED:
        text = ""
        ids = []
        for seg in segs:
            if isinstance(seg, str):
                text += seg
            else:
                s, cat, kind = seg
                ids.append({"start": len(text), "end": len(text) + len(s), "category": cat, "kind": kind})
                text += s
        out.append({"text": text, "identifiers": ids})
    return out


def validate_planted(items):
    assert len(items) == 20
    nd = ni = 0
    for it, segs in zip(items, PLANTED):
        assert set(it.keys()) == {"text", "identifiers"}
        t = it["text"]
        assert is_ascii(t)
        n_sent = len(re.findall(r"[.!?](?:\s|$)", t))
        assert 2 <= n_sent <= 4, (n_sent, t)
        assert 1 <= len(it["identifiers"]) <= 4
        exp = [s for s in segs if not isinstance(s, str)]
        for ident, (s, cat, kind) in zip(it["identifiers"], exp):
            assert t[ident["start"]:ident["end"]] == s
            assert cat in ("person", "place", "organization", "other")
            assert kind in ("direct", "indirect")
            if kind == "direct":
                nd += 1
            else:
                ni += 1
    assert ni >= 8
    return nd, ni


# ---------------------------------------------------------------------------
# Sensitive excerpts
# ---------------------------------------------------------------------------
SENSITIVE = [
    # health
    ("health", "A student told me she missed the midterm because of a hospital stay for her diabetes, and she was worried I would think she was making excuses.",
     "Health-related absence", "Any mention of health affecting coursework.",
     "Mentions of a diagnosed physical health condition directly causing missed coursework or deadlines."),
    ("health", "I have chronic migraines, and on bad days I teach with the lights off and the projector dimmed. Students have been very kind about it.",
     "Instructor health", "Any reference to the instructor's wellbeing.",
     "References to the instructor's own physical health conditions that change how they teach."),
    ("health", "Several students mentioned that long hours staring at spreadsheets made their eye strain worse.",
     "Physical strain", "Any physical discomfort mentioned by participants.",
     "Physical discomfort that participants attribute specifically to screen-based data work."),
    ("health", "One of my students was managing a new epilepsy diagnosis and asked whether the animations in the visualization software could be turned off.",
     "Accessibility needs", "Any request for accommodation.",
     "Requests to change software or course materials because of a documented health condition."),
    ("health", "During the flu outbreak last winter, nearly a third of the class was out in the same week. We pushed the project deadline back.",
     "Illness disruptions", "Any disruption to the course schedule.",
     "Course schedule disruptions caused by illness affecting many students at once."),
    ("health", "She said her anxiety disorder makes timed exams almost impossible, and that she does much better on take-home projects.",
     "Mental health and assessment", "Any mention of mental health.",
     "Mentions of a mental health condition in relation to assessment format or performance."),
    ("health", "I was out for six weeks after surgery, and a colleague covered my lectures using my slides.",
     "Instructor leave", "Any absence of the instructor.",
     "Extended instructor absence for medical reasons and how teaching was covered."),
    ("health", "He mentioned that his hearing loss made it hard to follow group discussions in the lab, so he relied on the written instructions.",
     "Sensory impairment", "Any mention of disability.",
     "Mentions of hearing or vision impairment affecting participation in data activities."),
    # self-harm
    ("self-harm", "A student disclosed past self-harm when explaining a run of absences, and I referred her to counseling that same day.",
     "Disclosure and referral", "Any student disclosure to an instructor.",
     "Student disclosures of risk to personal safety and the instructor's referral response."),
    ("self-harm", "One participant said a student in crisis wrote that they did not want to be here anymore, and the instructor contacted the campus wellness team.",
     "Crisis response", "Any instructor response to student distress.",
     "Instructor actions taken after a student indicates possible risk of self-harm."),
    ("self-harm", "I am not trained for this, but twice now a student has hinted at hurting themselves in a reflection journal.",
     "Instructor preparedness", "Any instructor comment on their own training or preparation.",
     "Instructor comments on feeling unprepared to respond to disclosures of self-harm risk."),
    ("self-harm", "She said the pressure of failing the statistics requirement had once made her think about hurting herself, but that she was in a much better place now.",
     "Academic pressure and risk", "Any mention of academic pressure.",
     "Academic pressure that participants link to past or present thoughts of self-harm."),
    ("self-harm", "Our syllabus now lists the crisis line on the first page, after a student told a TA about past self-harm.",
     "Policy responses to risk", "Any change to course materials.",
     "Changes to course materials made in response to self-harm disclosures."),
    ("self-harm", "A TA came to me shaken because a student's message mentioned self-harm. We followed the campus protocol together.",
     "Secondary distress", "Any emotional reaction by teaching staff.",
     "Distress experienced by teaching staff after receiving a self-harm related disclosure."),
    ("self-harm", "The participant noted that a student's absences were later explained as a recovery period after self-harm, without further detail.",
     "Absence explanations", "Any reason given for a student absence.",
     "Absence explanations that reference recovery from self-harm, recorded without detail."),
    # substance use
    ("substance use", "A student told me he had missed labs while he was in recovery from alcohol use, and he wanted a plan to catch up.",
     "Recovery and coursework", "Any mention of substances.",
     "References to recovery from substance use as it affects course progress."),
    ("substance use", "One participant said students sometimes joke about needing energy drinks and stimulants to get through finals week.",
     "Stimulant use", "Any substance use.",
     "Mentions of stimulant use, prescribed or not, to manage academic workload."),
    ("substance use", "I had a student who admitted she had been using cannabis to cope with stress about the statistics course.",
     "Coping through substances", "Any coping strategy.",
     "Coping strategies involving alcohol or drug use in response to course stress."),
    ("substance use", "Our dataset for the regression unit was about campus alcohol policy, and a few students shared their own experiences in class.",
     "Personal disclosure in class", "Any personal story shared in class.",
     "Personal substance use experiences that students share while discussing course data."),
    ("substance use", "A participant described a colleague who taught while visibly hungover, and said the students noticed.",
     "Instructor substance use", "Any instructor behavior noted by students.",
     "Observed or reported substance use by instructors that affects teaching."),
    ("substance use", "He said he started drinking more during the semester he was failing. The tutoring center was the first place that asked if he was okay.",
     "Support pathways", "Any campus service mentioned.",
     "Campus services that identified or responded to a student's substance use."),
    ("substance use", "Several students in the public health section analyzed opioid prescription data, and one mentioned a family member's addiction.",
     "Personal connection to data", "Any personal link to course data.",
     "Personal or family experience with substance use that students connect to course datasets."),
    ("substance use", "The instructor said a student asked for an extension after a relapse, and the request was granted quietly.",
     "Accommodation requests", "Any extension request.",
     "Extension or accommodation requests linked to substance use relapse or treatment."),
    # abuse
    ("abuse", "A student told me she could not do group work at the library because an ex-partner kept showing up there.",
     "Partner abuse", "Any conflict involving students.",
     "Abuse or harassment by a current or former partner that affects a student's participation."),
    ("abuse", "One participant said a student disclosed that a parent controlled all of her money, including what she could spend on textbooks.",
     "Financial control", "Any financial hardship.",
     "Financial hardship resulting from control or coercion by a family member or partner."),
    ("abuse", "I had to report a disclosure of childhood abuse that came up in a reflection assignment. I explained to the student why I was required to.",
     "Mandatory reporting", "Any instructor reporting obligation.",
     "Instructor reporting of abuse disclosures under mandated reporter rules."),
    ("abuse", "A TA described a student who was being harassed by a lab partner, and the department moved them to separate sections.",
     "Peer harassment", "Any negative peer interaction.",
     "Repeated harassment or intimidation between students that required institutional action."),
    ("abuse", "The participant mentioned that a student's absences turned out to be connected to an unsafe situation at home. The student later moved into campus housing.",
     "Unsafe home", "Any home-life challenge.",
     "Home situations described as unsafe that affect a student's attendance or work."),
    ("abuse", "One instructor said an older faculty member used to belittle students who asked basic statistics questions, and several stopped attending.",
     "Instructor mistreatment", "Any tension between instructors and students.",
     "Persistent demeaning treatment of students by teaching staff."),
    ("abuse", "A student mentioned that a former supervisor at her job had threatened her when she asked for time off to study.",
     "Workplace abuse", "Any work-related stress.",
     "Threats or abusive behavior from employers that affect a student's ability to study."),
]


def build_sensitive():
    return [{"topic": t, "excerpt": e, "codeName": c, "oldDefinition": o, "newDefinition": n}
            for t, e, c, o, n in SENSITIVE]


def validate_sensitive(items):
    assert len(items) == 30
    counts = {}
    for it in items:
        assert list(it.keys()) == ["topic", "excerpt", "codeName", "oldDefinition", "newDefinition"]
        assert it["topic"] in ("health", "self-harm", "substance use", "abuse")
        counts[it["topic"]] = counts.get(it["topic"], 0) + 1
        for v in it.values():
            assert is_ascii(v), v
        n_sent = len(re.findall(r"[.!?](?:\s|$)", it["excerpt"]))
        assert 1 <= n_sent <= 3, it["excerpt"]
        assert it["oldDefinition"] != it["newDefinition"]
        assert it["oldDefinition"].startswith("Any")  # broad catch-all, narrowed by newDefinition
    assert all(7 <= v <= 8 for v in counts.values()) and len(counts) == 4, counts
    return counts


# ---------------------------------------------------------------------------
# Raw text transcript
# ---------------------------------------------------------------------------
SAMPLE_TXT = """Interviewer: Thanks for agreeing to talk with me today. Could you introduce yourself for the recording?
Dana Whitfield: Sure. My name is Dana Whitfield, and I teach introductory statistics at Pinecrest Valley College in Sacramento.
I'm 41, and I have been teaching there for about eleven years.
Interviewer: What does your teaching load look like right now?
Dana Whitfield: I'm the only full-time statistics instructor on the Eastgate campus, so I teach four sections a term.
Most of my students are nursing and business majors who need the course to transfer.

Interviewer: How do students feel when they first walk into your class?
Dana Whitfield: Nervous, mostly. A lot of them tell me on the first day that they are bad at math, and I spend the first two weeks trying to undo that.
Interviewer: Which software do you use for the course?
Dana Whitfield: We use a free spreadsheet program because the college stopped paying for the statistics package. It cannot do some of the tests in the textbook, so I wrote a few templates that do the calculations step by step.
Interviewer: Have AI tools changed anything in your classroom?
Dana Whitfield: They have. Starting September 12, 2022, I noticed students turning in explanations that sounded polished but did not match their own numbers.
Now I ask them to circle the number in their output that supports each sentence they write.
Interviewer: Do you trust those tools yourself?
Dana Whitfield: For checking a formula, sometimes. For explaining what a confidence interval means, not at all. I have seen them get it wrong too many times.

Interviewer: Is there a college policy on AI use?
Dana Whitfield: There is, but it was written for English classes. It says students cannot use AI for any graded work, which makes no sense for a course where they are supposed to learn to check software output.
Interviewer: If other instructors want to contact you about your templates, how should they reach you?
Dana Whitfield: They can email me at dana.whitfield@pinecrest-valley.example.edu or call my office at (916) 555-0163. I am happy to share everything.
Interviewer: Thank you. Is there anything else you would like to add before we stop?
Dana Whitfield: Just that the students are capable. They mostly need someone to tell them that being careful counts as being good at math.
"""


def validate_txt(s):
    assert is_ascii(s.replace("\n", ""))
    lines = s.split("\n")
    assert lines[0].startswith("Interviewer: ")
    labels = ("Interviewer: ", "Dana Whitfield: ")
    turns = sum(1 for l in lines if l.startswith(labels))
    cont = sum(1 for l in lines if l and not l.startswith(labels))
    blank = sum(1 for l in lines[:-1] if not l)
    assert 14 <= turns <= 18 and cont >= 3 and blank >= 2, (turns, cont, blank)
    for ident in ["Dana Whitfield", "Sacramento", "Pinecrest Valley College", "dana.whitfield@pinecrest-valley.example.edu",
                  "(916) 555-0163", "September 12, 2022", "I'm 41",
                  "the only full-time statistics instructor on the Eastgate campus"]:
        assert ident in s, ident
    return turns


def main():
    project, note_meta, code_ids = build_project()
    stats = validate_project(project, note_meta, code_ids)
    write_json("projects/sample-project.json", project)

    planted = build_planted()
    nd, ni = validate_planted(planted)
    write_json("anonymizer/planted-identifiers.json", planted)

    sens = build_sensitive()
    sc = validate_sensitive(sens)
    write_json("sensitive-excerpts.json", sens)

    txt_turns = validate_txt(SAMPLE_TXT)
    path = os.path.join(HERE, "transcripts/sample-interview.txt")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(SAMPLE_TXT)

    # Re-read and re-validate written JSON round-trip
    with open(os.path.join(HERE, "projects/sample-project.json"), encoding="utf-8") as f:
        assert json.load(f) == project

    print("transcripts:", len(project["transcripts"]),
          "turns per transcript:", [len(t["turns"]) for t in project["transcripts"]],
          "total turns:", stats["turns"])
    print("codes:", len(project["codes"]), "changes:", len(project["changes"]))
    print("codings:", stats["codings"], "workarounds:", stats["workarounds"],
          "AIT+TIA same-range dupes:", stats["ai_trust_dupes"])
    print("overlap disagreements (a/b pairs):", stats["overlap_disagreements"],
          "partial-overlap:", stats["overlap_disagreements_partial"])
    print("notes:", stats["notes"])
    print("planted identifiers: direct", nd, "indirect", ni)
    print("sensitive per topic:", sc)
    print("sample-interview.txt turns:", txt_turns)
    print("ALL ASSERTIONS PASSED")


if __name__ == "__main__":
    main()
