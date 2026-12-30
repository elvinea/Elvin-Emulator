// Checks the bank against PKHeX, which was written separately from it: make saves here and read them there, then the other way round.
using System; using System.IO; using System.Linq; using System.Text; using System.Collections.Generic; using PKHeX.Core; using static System.Buffers.Binary.BinaryPrimitives;
static class Check {
  static readonly string[] Names = { "rb", "y", "gs", "c", "rs", "e", "frlg", "dp", "pt", "hgss", "bw", "b2w2" };
  static Random R = new(7);
  static SaveFile Blank(string g) {
    byte[] Three(uint key) { var d = new byte[0x20000]; for (int h = 0; h < 2; h++) for (int i = 0; i < 14; i++) { var s = d.AsSpan(h * 0xE000 + i * 0x1000, 0x1000); int id = (i + 5) % 14; WriteUInt16LittleEndian(s[0xFF4..], (ushort)id); WriteUInt32LittleEndian(s[0xFF8..], 0x08012025); WriteUInt32LittleEndian(s[0xFFC..], (uint)(10 + h)); if (id == 0) { WriteUInt32LittleEndian(s[0xAC..], key); s[0xF20] = 1; s[..8].Fill(0xFF); } } return d; }
    byte[] Four(int g4, int s4, int at) { var d = new byte[0x80000]; for (int h = 0; h < 2; h++) foreach (var (o, n) in new[] { (0, g4), (at, s4) }) { var b = d.AsSpan(h * 0x40000 + o, n); WriteUInt32LittleEndian(b[^0x14..], (uint)(3 + h)); WriteUInt32LittleEndian(b[^0x10..], (uint)(3 + h)); WriteUInt32LittleEndian(b[^0xC..], (uint)n); WriteUInt32LittleEndian(b[^8..], 0x20060623); } return d; }
    SaveFile S(byte[] d) { return SaveUtil.GetSaveFile(d) ?? throw new Exception("PKHeX doesn't know this " + g); }
    switch (g) {
      case "rb": return new SAV1(LanguageID.English, GameVersion.RB); case "y": { var s = new SAV1(LanguageID.English, GameVersion.YW); s.Data[0x29C3] = 0x54; return s; }
      case "gs": return new SAV2(LanguageID.English, GameVersion.GS); case "c": return new SAV2(LanguageID.English, GameVersion.C);
      case "rs": return S(Three(0)); case "e": return S(Three(0x12345678)); case "frlg": return S(Three(1));
      case "dp": return S(Four(0xC100, 0x121E0, 0xC100)); case "pt": return S(Four(0xCF2C, 0x121E4, 0xCF2C)); case "hgss": return S(Four(0xF628, 0x12310, 0xF700));
      case "bw": return new SAV5BW(); default: return new SAV5B2W2(); }
  }
  static PKM Rand(SaveFile s) {
    var p = s.BlankPKM; int g = p.Format; ushort sp = (ushort)R.Next(1, s.MaxSpeciesID + 1);
    p.PID = (uint)R.NextInt64(); p.Species = sp; p.Language = 2; int lv = R.Next(2, 101); p.TID16 = (ushort)R.Next(65536); if (g > 2) p.SID16 = (ushort)R.Next(65536);
    if (R.Next(6) == 0 && g > 2) p.PID = (p.PID & 0xFFFF) | ((p.PID & 0xFFFF) ^ (uint)(p.TID16 ^ p.SID16)) << 16;
    p.EXP = Experience.GetEXP((byte)lv, p.PersonalInfo.EXPGrowth); if (g <= 2) p.Stat_Level = (byte)lv;
    p.OriginalTrainerName = new[] { "RED", "James", "Zoë", "A1", "MAY♀" }[R.Next(g == 1 ? 2 : g == 2 ? 2 : 5)];
    p.Nickname = R.Next(3) == 0 ? new[] { "Bitey", "MR. T", "Oh-No!?", "ZAPPY" }[R.Next(4)] : SpeciesName.GetSpeciesNameGeneration(sp, 2, (byte)g);
    if (g >= 4) p.IsNicknamed = p.Nickname != SpeciesName.GetSpeciesNameGeneration(sp, 2, (byte)g);
    var mv = Enumerable.Range(1, s.MaxMoveID).Where(m => m != 165).OrderBy(_ => R.Next()).Take(R.Next(1, 5)).Select(x => (ushort)x).ToArray(); for (int i = 0; i < mv.Length; i++) p.SetMove(i, mv[i]);
    p.Move1_PPUps = R.Next(4); if (mv.Length > 1) p.Move2_PPUps = R.Next(4); p.HealPP();
    for (int i = 0; i < 6; i++) { if (g > 2) p.SetIV(i, R.Next(32)); else p.SetIV(i, R.Next(16)); p.SetEV(i, R.Next(g > 2 ? 86 : 65536)); }
    if (g >= 2) { var h = s.HeldItems.ToArray(); if (h.Length > 0 && R.Next(2) == 0) p.HeldItem = h[R.Next(h.Length)]; }
    if (g == 3) { var k = (PK3)p; k.Ball = (byte)R.Next(1, 13); k.Version = (GameVersion)R.Next(1, 6); k.MetLevel = 5; k.MetLocation = 20; k.AbilityBit = k.PersonalInfo.HasSecondAbility && (k.PID & 1) == 1; k.MarkingValue = (byte)R.Next(16); k.PokerusStrain = R.Next(3); k.ContestCool = (byte)R.Next(256); WriteUInt32LittleEndian(k.Data[0x4C..], (uint)R.NextInt64() & 0x87FF8000u | (uint)(R.Next(5) | R.Next(5) << 3 | R.Next(5) << 6 | R.Next(5) << 9 | R.Next(5) << 12)); k.OriginalTrainerGender = (byte)R.Next(2); }
    if (g >= 4) { p.Gender = EntityGender.GetFromPID(sp, p.PID); p.Ball = (byte)R.Next(1, 17); p.Version = g == 4 ? new[] { GameVersion.D, GameVersion.Pt, GameVersion.HG, GameVersion.E }[R.Next(4)] : new[] { GameVersion.W, GameVersion.B2, GameVersion.D }[R.Next(3)]; p.MetLevel = 9; p.MetLocation = 16; p.MetDate = new DateOnly(2011, 3, 4); p.OriginalTrainerGender = (byte)R.Next(2); p.RefreshAbility(R.Next(g == 5 ? 3 : 2)); if (p is PK5 q) { q.Nature = (Nature)R.Next(25); } }
    if (g > 2) p.RefreshChecksum(); p.ResetPartyStats();
    return p;
  }
  static string Line(PKM p, int box, int i) {
    int g = p.Format; var st = GameInfo.GetStrings("en"); var it = p.SpriteItem; if (g == 1 || it == 128) it = 0; if (g >= 4) it = p.HeldItem;
    string item = it == 0 ? "" : GameInfo.Strings.GetItemStrings(EntityContext.Gen5, GameVersion.B2)[it]; string def = SpeciesName.GetSpeciesNameGeneration(p.Species, 2, (byte)g);
    bool nicked = g >= 4 ? p.IsNicknamed : p.Nickname.Replace('’', '\'') != def.Replace('’', '\''); string mv = string.Join("/", p.Moves.Where(m => m != 0).Select(m => st.movelist[m]));
    return $"{box}.{i} {SpeciesName.GetSpeciesNameGeneration(p.Species, 2, 5)} L{p.CurrentLevel} g{p.Gender} s{(p.IsShiny ? 1 : 0)} f{p.Form} [{(nicked ? p.Nickname : "")}] {p.OriginalTrainerName} {p.TID16} {item} | {mv}" + (g >= 3 ? $" | {(p.Nature)} {st.abilitylist[p.Ability]}" : "");
  }
  static string Dump(SaveFile s) {
    var o = new StringBuilder(); for (int i = 0; i < s.PartyCount; i++) o.AppendLine(Line(s.GetPartySlotAtIndex(i), -1, i));
    for (int b = 0; b < s.BoxCount; b++) for (int i = 0; i < s.BoxSlotCount; i++) { var p = s.GetBoxSlotAtIndex(b, i); if (p.Species != 0) o.AppendLine(Line(p, b, i)); }
    o.Append("dex "); for (ushort n = 1; n < 650; n++) o.Append(n > s.MaxSpeciesID ? '0' : s.GetCaught(n) ? '2' : s.GetSeen(n) ? '1' : '0'); o.AppendLine(); if (s is SAV2 { Version: GameVersion.C } c2) o.AppendLine("gs ball " + (c2.IsEnabledGSBallMobileEvent ? 1 : 0));
    return o.ToString().Replace("\r", "");
  }
  static SaveFile Load(string f) { var d = File.ReadAllBytes(f); return SaveUtil.GetSaveFile(d); }
  static byte[] Raw(PKM p) { var r = new byte[144]; int g = p.Format; r[0] = (byte)g; if (g <= 2) { var t = new byte[g == 1 ? 69 : 73]; p.WriteDecryptedDataStored(t); int body = g == 1 ? 44 : 48; r[4] = t[1]; t.AsSpan(3, g == 1 ? 33 : 32).CopyTo(r.AsSpan(5)); t.AsSpan(3 + body, 22).CopyTo(r.AsSpan(4 + 34)); } else p.Data[..(g == 3 ? 80 : 136)].CopyTo(r.AsSpan(4)); return r; }
  static PKM Back(ReadOnlySpan<byte> r) { int g = r[0]; if (g <= 2) { var t = r.Slice(5, g == 1 ? 33 : 32).ToArray(); var ot = r.Slice(38, 11); var nk = r.Slice(49, 11); return g == 1 ? new PK1(t, ot, nk) : new PK2(t, ot, nk); } var d = r.Slice(4, g == 3 ? 80 : 136).ToArray(); return g == 3 ? new PK3(d) : g == 4 ? new PK4(d) : new PK5(d); }
  static int Main(string[] a) {
    Console.OutputEncoding = new UTF8Encoding(false);
    switch (a[0]) {
      case "tables": Gen.Run(a[1]); return 0;
      case "make": foreach (var g in Names) {
        var s = Blank(g); s.OT = "James"; s.TID16 = 12345; for (int i = 0; i < 3; i++) s.SetPartySlotAtIndex(Rand(s), i); for (int i = 0; i < 80; i++) { var n = (ushort)R.Next(1, s.MaxSpeciesID + 1); if (i % 3 > 0) s.SetSeen(n, true); if (i % 3 != 1) s.SetCaught(n, true); }
        int per = g is "rb" or "y" or "gs" or "c" ? 1 : 2;
        for (int b = 0; b < s.BoxCount; b += (b < 3 ? 1 : 4)) for (int i = 0, n = 0; n < 12; n++, i += per) s.SetBoxSlotAtIndex(Rand(s), b, i, EntityImportSettings.None);
        var d = s.Write().ToArray(); if (d.Length == 0x10000) d = d[..0x8000]; File.WriteAllBytes($"{a[1]}/{g}.sav", d); var t = Load($"{a[1]}/{g}.sav"); if (t == null || t.GetType() != s.GetType()) Console.WriteLine("PKHeX can't reload " + g); else File.WriteAllText($"{a[1]}/{g}.txt", Dump(t)); } return 0;
      case "practice": { // pretend saves, so the bank can be tried without touching a real one
        void Save(string g, GameVersion v, params (int s, int l, int item, bool shiny)[] who) {
          var s = Blank(g); s.OT = "Sam"; s.TID16 = 4242; int n = 0;
          foreach (var w in who) { var p = s.BlankPKM; int f = p.Format; p.PID = (uint)R.NextInt64(); p.Species = (ushort)w.s; p.Language = 2; p.TID16 = 4242; p.OriginalTrainerName = "Sam"; p.Nickname = SpeciesName.GetSpeciesNameGeneration((ushort)w.s, 2, (byte)f);
            p.EXP = Experience.GetEXP((byte)w.l, p.PersonalInfo.EXPGrowth); if (f <= 2) p.Stat_Level = (byte)w.l; for (int i = 0; i < 6; i++) p.SetIV(i, R.Next(f > 2 ? 32 : 16));
            if (w.shiny) { if (f <= 2) { p.IV_ATK = 14; p.IV_DEF = 10; p.IV_SPE = 10; p.IV_SPA = 10; } else p.PID = (p.PID & 0xFFFF) | ((p.PID & 0xFFFF) ^ 4242) << 16; }
            Span<ushort> m = stackalloc ushort[4]; GameData.GetLearnSource(v).SetEncounterMoves((ushort)w.s, 0, (byte)w.l, m); p.SetMoves(m); p.HealPP(); p.HeldItem = w.item;
            if (f >= 3) { p.Ball = 4; p.Version = v; p.MetLevel = (byte)w.l; p.MetLocation = 16; } if (p is PK3 k) k.AbilityBit = k.PersonalInfo.HasSecondAbility && (k.PID & 1) == 1;
            if (f >= 4) { p.Gender = EntityGender.GetFromPID((ushort)w.s, p.PID); p.MetDate = new DateOnly(2026, 12, 30); p.RefreshAbility((int)(p.PID & 1)); } if (p is PK5 q) q.Nature = (Nature)(q.PID % 25);
            if (f > 2) p.RefreshChecksum(); p.ResetPartyStats(); if (n < 2) s.SetPartySlotAtIndex(p, n); else s.SetBoxSlotAtIndex(p, 0, n - 2); n++; }
          var d = s.Write().ToArray(); File.WriteAllBytes($"{a[1]}/practice-{g}.sav", d.Length == 0x10000 ? d[..0x8000] : d); }
        Save("y", GameVersion.YW, (25, 22, 0, false), (7, 14, 0, false), (64, 30, 0, false), (93, 28, 0, false), (75, 27, 0, false), (133, 25, 0, false), (143, 34, 0, false), (130, 31, 0, false), (1, 12, 0, false));
        Save("c", GameVersion.C, (155, 18, 0, false), (175, 10, 0, false), (64, 29, 0, false), (95, 26, 143, false), (130, 30, 0, true), (201, 12, 0, false), (197, 33, 0, false), (232, 36, 0, false), (6, 41, 0, false));
        Save("e", GameVersion.E, (257, 40, 0, false), (282, 34, 0, false), (366, 25, 192, false), (67, 31, 0, false), (381, 45, 0, false), (330, 47, 0, false), (134, 30, 0, false), (359, 38, 0, true));
        Save("pt", GameVersion.Pt, (395, 41, 0, false), (448, 38, 0, false), (125, 33, 322, false), (233, 35, 324, false), (445, 52, 0, false), (93, 30, 0, false), (407, 29, 0, false), (282, 40, 0, true));
        Save("b2w2", GameVersion.B2, (500, 42, 0, false), (571, 40, 0, false), (525, 29, 0, false), (533, 30, 0, false), (635, 64, 0, false), (75, 33, 0, false), (609, 45, 0, false), (445, 50, 0, false));
        return 0; }
      case "read": { int bad = 0; foreach (var f in a.Skip(1)) { var s = Load(f); if (s == null) { Console.WriteLine("PKHeX doesn't recognise " + f); bad = 1; continue; } if (!s.ChecksumsValid) { Console.WriteLine("bad checksum in " + f + "\n" + s.ChecksumInfo); bad = 1; } File.WriteAllText(f + ".pkhex", Dump(s)); } return bad; }
      case "convert": { // each record: what it was, then what the bank made of it
        var d = File.ReadAllBytes(a[1]); var diff = new SortedDictionary<string, int>(); int n = 0, sick = 0; var ex = new Dictionary<string, string>();
        for (int at = 0; at + 288 <= d.Length; at += 288) {
          var x = Back(d.AsSpan(at, 144)); var y = Back(d.AsSpan(at + 144, 144)); int g = x.Format, h = y.Format; n++;
          void Bad(string w, object p = null, object q = null) { sick++; var k = $"{g}>{h} {w}"; diff[k] = diff.GetValueOrDefault(k) + 1; ex.TryAdd(k, $"{x.Species} {x.Nickname}: {p} / {q}"); }
          if (h > 2 && !y.ChecksumValid) Bad("checksum");
          PKM z = null; if (g == 1 && h == 2) z = ((PK1)x).ConvertToPK2(); if (g == 2 && h == 1) z = ((PK2)x).ConvertToPK1(); if (g == 3 && h == 4) z = ((PK3)x).ConvertToPK4(); if (g == 4 && h == 5) z = ((PK4)x).ConvertToPK5();
          if (z != null) { if (h == 4 && z.HeldItem == 5) z.HeldItem = 0; /* nothing can hold a Safari Ball */ var p = Raw(z); var q = Raw(y); for (int i = 4; i < 144; i++) if (p[i] != q[i]) { int o = g <= 2 && h <= 2 ? i - 5 : i - 4;
              if (h >= 4 && (o is 6 or 7 or (>= 0x7B and <= 0x7D) or (>= 0x28 and < 0x38) or (>= 0x48 and < 0x5E) or (>= 0x68 and < 0x78))) continue; // checksum, today's date, moves (HMs are kept here), leftovers after names
              if (h == 1 && o is 1 or 2) continue; if (h == 1 && (o is >= 8 and < 12 or >= 0x1D and < 0x21)) continue;
              Bad($"byte {o:X2}", p[i], q[i]); break; } }
          if (x.Species != y.Species) Bad("species"); if (x.CurrentLevel != y.CurrentLevel) Bad("level"); if (x.TID16 != y.TID16) Bad("tid"); if (x.IsShiny != y.IsShiny) Bad("shiny");
          if (x.Gender != y.Gender && x.Species != 292) Bad("gender", x.Gender, y.Gender); if (x.Species == 201 && x.Form != y.Form) Bad("letter", x.Form, y.Form); if (g > 2 && h > 2 && x.Nature != y.Nature) Bad("nature", x.Nature, y.Nature);
          if (y.OriginalTrainerName.Replace('’', '\'') != x.OriginalTrainerName.Replace('’', '\'') && !y.OriginalTrainerName.Contains('?') && !(h <= 2)) Bad("trainer", x.OriginalTrainerName, y.OriginalTrainerName);
          if (h >= 3 && g >= 3) { for (int i = 0; i < 6; i++) if (x.GetIV(i) != y.GetIV(i) || x.GetEV(i) != y.GetEV(i)) { Bad("stats"); break; } if (y.Ability != 0 && !y.PersonalInfo.AbilityCount.Equals(0) && y.PersonalInfo.GetIndexOfAbility(y.Ability) < 0) Bad("ability", x.Ability, y.Ability); }
          if (h == 3) { var k = (PK3)y; if (k.AbilityBit != (k.PersonalInfo.HasSecondAbility && (k.PID & 1) == 1)) Bad("ability bit"); if (k.EVTotal > 510) Bad("training"); }
          var keep = x.Moves.Where(m => m != 0 && m <= y.MaxMoveID).ToArray(); if (!y.Moves.Where(m => m != 0).SequenceEqual(keep)) Bad("moves"); for (int i = 0; i < 4; i++) if (y.GetMovePP(y.GetMove(i), new[] { y.Move1_PPUps, y.Move2_PPUps, y.Move3_PPUps, y.Move4_PPUps }[i]) < new[] { y.Move1_PP, y.Move2_PP, y.Move3_PP, y.Move4_PP }[i]) Bad("too much PP");
          if (y.HeldItem != 0 && h != 1 && !(h == 2 ? new SAV2() : h == 3 ? new SAV3E() : h == 4 ? (SaveFile)new SAV4HGSS() : new SAV5B2W2()).HeldItems.Contains((ushort)y.HeldItem) && g != 1) Bad("item", x.HeldItem, y.HeldItem);
        }
        foreach (var k in diff) Console.WriteLine($"{k.Key}: {k.Value} times, such as {ex[k.Key]}"); Console.WriteLine($"{n} conversions compared, {sick} complaints"); return sick > 0 ? 1 : 0; }
      case "gifts": { int bad = 0, n = 0; foreach (var f in Directory.GetFiles(a[1], "g0*.sav").Order()) {
          var s = Load(f); if (s == null || !s.ChecksumsValid) { Console.WriteLine("bad save " + f + " " + s?.ChecksumInfo); bad++; continue; }
          var names = File.ReadAllLines(f[..^4]); var st = ((IMysteryGiftStorageProvider)s).MysteryGiftStorage;
          for (int i = 0; i < names.Length; i++, n++) { var raw = File.ReadAllBytes(Path.Combine(a[2], names[i])); string why = "";
            if (s is SAV4 s4) { var card = new PCD(raw); bool pgt = raw.Length == PGT.Size; var got = pgt ? null : s4.Mystery.GetMysteryGiftPCD(i); var g = s4.Mystery.GetMysteryGiftPGT(i); var want = pgt ? new PGT(raw).Write().ToArray() : card.Write().ToArray();
              if (got != null) { var x = got.Data.ToArray(); want[0x348] = want[0x350] = 0; WriteInt32LittleEndian(want.AsSpan(0x354), 9860); if (!x.SequenceEqual(want)) why += " card at " + Enumerable.Range(0, x.Length).First(k => x[k] != want[k]).ToString("X"); if (!s4.Mystery.GetMysteryGiftReceivedFlag(card.CardID)) why += " flag"; }
              var y = g.Data.ToArray(); if (y[2] != (s4 is SAV4DP ? i + 1 : i)) why += " link " + y[2]; y[2] = want[2]; if (!y.SequenceEqual(want.Take(PGT.Size))) why += " gift"; if (g.CardType is 1 or 2 && g.PK.Species == 0) why += " species"; if (!s4.IsMysteryGiftUnlocked || !s4.Mystery.IsDeliveryManActive) why += " menu"; }
            else { var x = st.GetMysteryGift(i).Data.ToArray(); raw[0xB4] &= 0xFD; if (!x.SequenceEqual(raw)) why += " card"; }
            if (why != "") { if (bad++ < 5) Console.WriteLine(f + " " + names[i] + why); } } }
        Console.WriteLine($"{n} cards in saves, {bad} complaints"); return bad > 0 ? 1 : 0; }
      case "cards": { var o = a[1]; int k = 0; foreach (var c in EncounterEvent.MGDB_G4.OfType<PCD>().Take(400)) File.WriteAllBytes($"{o}/{k++:000}.pcd", c.Write().ToArray()); k = 0; foreach (var c in EncounterEvent.MGDB_G5.Take(400)) File.WriteAllBytes($"{o}/{k++:000}.pgf", c.Write().ToArray()); Console.WriteLine("cards " + Directory.GetFiles(o).Length); return 0; }
      case "moves": foreach (var c in EncounterEvent.MGDB_G5.Where(c => c.IsEntity && c.Move1 == 0 && !c.IsEgg)) { var y = c.ConvertToPKM(new SAV5B2W2()); Console.WriteLine($"{c.Species} L{y.CurrentLevel} {y.Move1},{y.Move2},{y.Move3},{y.Move4}"); } return 0;
      case "event": { int bad = 0, n = 0; var why2 = new SortedDictionary<string, int>(); var eg = new Dictionary<string, string>(); foreach (var f in Directory.GetFiles(a[1], "*.out").Order()) { var y = Back(File.ReadAllBytes(f)); var src = f[..^4]; var raw = File.ReadAllBytes(src); MysteryGift c = src.EndsWith("pcd") ? new PCD(raw) : new PGF(raw); n++; if (c is PGF w) { var mg = EncounterEvent.MGDB_G5.First(z => z.Data.SequenceEqual(raw)); if (raw[4] == 0) y.Version = mg.RestrictVersion switch { 1 => GameVersion.W, 2 => GameVersion.B, 4 => GameVersion.W2, 8 => GameVersion.B2, 12 => GameVersion.B2, _ => y.Version }; if (raw[0x1D] == 0 && mg.RestrictLanguage > 0 && mg.RestrictLanguage != 2) { y.Language = mg.RestrictLanguage; if (!y.IsNicknamed) y.Nickname = SpeciesName.GetSpeciesNameGeneration(y.Species, y.Language, 5); } y.RefreshChecksum(); } if (y.Language == 1 && !y.IsNicknamed) { y.Nickname = SpeciesName.GetSpeciesNameGeneration(y.Species, 1, 5); y.RefreshChecksum(); } var la = new LegalityAnalysis(y); if (!y.ChecksumValid || y.Species != c.Species || !la.Valid) { bad++; var why = $"g{y.Format} lang{y.Language} " + la.Report().Split('\n').FirstOrDefault(l => l.Contains("Invalid")); why2[why] = why2.GetValueOrDefault(why) + 1; eg[why] = Path.GetFileName(src) + " " + c.CardTitle; } } foreach (var k in why2) Console.WriteLine($"{k.Value} x {k.Key.Trim()} e.g. {eg[k.Key]}"); Console.WriteLine($"{n} event Pokémon checked, {bad} complaints"); return bad > 0 ? 1 : 0; }
    } return 2;
  }
}
