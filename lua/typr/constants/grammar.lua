-- Per grammar point of lua/typr/constants/sentences.lua:
--   note  the rule in one line, shown with the sentence (sentences mode) or
--         after it (gaps, dictation)
--   alternatives  groups of words that are all right in a gap ("might could
--         may | can't couldn't"): typing one for another counts as right
--   gaps  the words the gaps mode blanks out, space-separated (lowercase,
--         as written; the first 3 found in a sentence). "*ing": any word
--         with that ending.
return {
  -- collocations (lua/typr/constants/collocations.lua: the gap is the bracketed word)
  ["make / do"] = { note = "make: create, decide, plan · do: tasks, work, favors", gaps = "" },
  ["take / have / get / pay"] = { note = "take a break · have a look · get in touch · pay attention", gaps = "" },
  ["adjective + noun"] = { note = "heavy rain · strong competition · sharp increase", gaps = "" },
  ["verb + preposition"] = { note = "depend on · insist on · apologize for · agree with", gaps = "" },
  ["adverb + adjective"] = { note = "highly unlikely · fully aware · deeply moved", gaps = "" },
  ["work and business"] = { note = "meet a deadline · reach an agreement · raise an issue", gaps = "" },
  ["present perfect"] = {
    note = "have/has + done: past action, present result",
    gaps = "have has haven't hasn't i've we've they've you've ever never since for yet already just",
  },
  ["past simple and continuous"] = {
    note = "was doing (background) + did (the event)",
    gaps = "was were wasn't weren't while when as",
  },
  ["future forms"] = {
    note = "will: decision · going to: plan · present: timetable",
    gaps = "will won't going i'll we'll you'll it'll they'll she'll he'll shall leaves starts begins arrives departs opens are is am i'm we're they're",
  },
  ["future continuous and perfect"] = {
    note = "will be doing (in progress) · will have done (by then)",
    gaps = "will won't be have been by i'll we'll they'll she'll he'll",
  },
  ["used to and would"] = {
    note = "used to / would + verb: past habits, not now",
    gaps = "used use would didn't wouldn't",
  },
  ["first conditional"] = {
    note = "if + present, will + verb: a real possibility",
    alternatives = "will can may might | won't can't",
    gaps = "if will won't unless i'll we'll you'll it'll they'll she'll he'll when as",
  },
  ["second conditional"] = {
    note = "if + past, would + verb: unreal now or unlikely",
    alternatives = "would could might",
    gaps = "if would wouldn't were could might i'd we'd you'd they'd she'd he'd had didn't",
  },
  ["third conditional"] = {
    note = "if + had done, would have done: the unreal past",
    alternatives = "would could might | wouldn't couldn't",
    gaps = "if had hadn't would wouldn't have could might i'd we'd you'd they'd she'd he'd",
  },
  ["mixed conditionals"] = {
    note = "if + had done, would + verb now (past → present)",
    alternatives = "would could might",
    gaps = "if had hadn't would wouldn't were wasn't weren't be have i'd we'd you'd they'd she'd he'd",
  },
  ["conditionals without if"] = {
    note = "Had I… / Should you… / Were it…: if, inverted",
    alternatives = "provided providing",
    gaps = "had should were otherwise provided providing supposing suppose but without assuming given it not",
  },
  ["unless and provided that"] = {
    note = "unless = if not · provided (that) = only if",
    alternatives = "provided providing",
    gaps = "unless provided providing long condition case as only even supposing assuming",
  },
  ["wishes and regrets"] = {
    note = "wish + past (now) · wish + had done (the past)",
    alternatives = "would could",
    gaps = "wish wished only had hadn't would could were rather regret regrets time high",
  },
  ["reported speech"] = {
    note = "said (that) + tense back: is → was, will → would",
    gaps = "said told asked explained had would whether if could was were wanted wondered advised reminded warned suggested denied to not having",
  },
  ["reporting with passive"] = {
    note = "It is said that… / He is said to have done…",
    gaps = "is are was were said believed thought reported expected known considered understood claimed been to have",
  },
  ["passive voice"] = {
    note = "be + done: the action matters, not who did it",
    gaps = "is are was were been being be by isn't aren't wasn't weren't",
  },
  ["advanced passive"] = {
    note = "being done · having been done · get + done",
    gaps = "been being be having get got gets getting had was were is are seen asked",
  },
  ["causative have and get"] = {
    note = "have / get something done: someone else does it",
    gaps = "have has had having get got gets getting",
  },
  ["modals of deduction"] = {
    note = "must (sure) · might / could (maybe) · can't (sure not)",
    alternatives = "might could may | can't couldn't",
    gaps = "must might can't could may couldn't mustn't have be",
  },
  ["modals of obligation and advice"] = {
    note = "must / have to (necessary) · should (advice)",
    alternatives = "mustn't can't",
    gaps = "must mustn't have has had should shouldn't ought needn't need don't doesn't didn't better supposed required allowed permitted",
  },
  ["advanced modals"] = {
    note = "should have done (regret) · needn't have done",
    alternatives = "might could may",
    gaps = "should shouldn't needn't could couldn't might would wouldn't ought must have been may will can insist be",
  },
  ["gerunds and infinitives"] = {
    note = "enjoy doing · decide to do · stop doing / to do",
    gaps = "*ing to",
  },
  ["defining relative clauses"] = {
    note = "who / which / that + clause: which one (no commas)",
    alternatives = "that which | who that",
    gaps = "who which that whose where when whom why",
  },
  ["non-defining relative clauses"] = {
    note = ", who / which …,: extra information, between commas",
    gaps = "who which whose where when whom",
  },
  ["participle clauses"] = {
    note = "Doing… / Having done… / Done…: a shorter clause",
    gaps = "having *ing *ed given known written taken seen built made told left found kept been",
  },
  ["comparatives and superlatives"] = {
    note = "-er / more … than · the -est / most · as … as",
    alternatives = "further farther",
    gaps = "more most less least than as better best worse worst further farther fewer *est *er",
  },
  ["so, such, too, enough"] = {
    note = "so + adjective · such (a) + noun · too / enough",
    gaps = "so such too enough that",
  },
  ["linking words"] = {
    note = "because, so, although, however: join two ideas",
    alternatives = "although though | however nevertheless nonetheless | because since as | so therefore | while whereas",
    gaps = "although though however despite because so therefore while whereas even since but also unless order addition instead result otherwise as case first then hand",
  },
  ["contrast and concession"] = {
    note = "although + clause · despite / in spite of + noun or -ing",
    alternatives = "although though | however nevertheless nonetheless | while whereas | despite notwithstanding",
    gaps = "although though despite however whereas while even much nevertheless nonetheless regardless albeit spite yet still whatever however no matter as may",
  },
  ["discourse markers"] = {
    note = "However, / Moreover, / As a result,: guide the reader",
    alternatives = "moreover furthermore besides | however nevertheless nonetheless | therefore consequently thus hence | admittedly granted",
    gaps = "however moreover furthermore therefore consequently nevertheless meanwhile besides indeed otherwise instead thus hence overall actually anyway admittedly firstly finally result contrary addition words short fact other hand whole said speaking all turns far concerned being case token same",
  },
  ["emphasis and hedging"] = {
    note = "do + verb (emphasis) · seem / tend / may (softer)",
    alternatives = "seem appear | seems appears | seemed appeared | perhaps possibly maybe | may might could | likely probably",
    gaps = "do does did seem seems seemed appear appears appeared tend tends likely unlikely arguably perhaps may might somewhat fairly quite rather apparently certainly indeed really possibly probably slightly suggest suggests could argued extent would say anything",
  },
  ["inversion"] = {
    note = "Never / Rarely / Not only + aux + subject (formal)",
    gaps = "never rarely seldom hardly scarcely barely little only not no sooner nowhere under have has had did does do was were is are could would should will can nor so such",
  },
  ["cleft sentences"] = {
    note = "It was X that… / What I need is…: puts the focus",
    gaps = "it was is what that who all reason thing where why when",
  },
  ["nominalization and formal style"] = {
    note = "decide → decision: nouns make writing formal",
    gaps = "*tion *sion *ment *ance *ence *ity *ness *sal *ure *ency *ancy *ism increase growth approval demand decision decline rise failure refusal",
  },
  ["subjunctive and formal requests"] = {
    note = "insist / essential that + base verb: that he go",
    gaps = "that be should were essential vital imperative important crucial necessary recommend recommended insist insisted suggest suggested request requested demand demanded propose proposed require required ask asked advise advised urge urged",
  },
  ["phrasal verbs in context"] = {
    note = "verb + particle: put off, run out of, bring up",
    gaps = "up out off down over through back away around along forward across into on in round",
  },
}
