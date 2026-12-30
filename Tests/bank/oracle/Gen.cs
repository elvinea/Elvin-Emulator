using System; using System.IO; using System.Linq; using System.Text; using System.Collections.Generic; using PKHeX.Core;
static class Gen {
  static string Q(string s) { var b = new StringBuilder("\""); foreach (var x in Encoding.UTF8.GetBytes(s ?? "")) b.Append(x < 32 || x > 126 || x == '"' || x == '\\' ? "\\" + Convert.ToString(x, 8).PadLeft(3, '0') : ((char)x).ToString()); return b.Append('"').ToString(); }
  static string L<T>(IEnumerable<T> v) { var s = new StringBuilder(); int i = 0; foreach (var x in v) { s.Append(x).Append(','); if (++i % 24 == 0) s.Append("\n\t"); } return s.ToString(); }
  public static void Run(string path) {
    var o = new StringBuilder("// Made by Tests/bank/oracle from PKHeX.Core (GPL 3, https://github.com/kwsch/PKHeX). Facts about the games: numbers, names and alphabets. Don't edit.\n#include <stdint.h>\n");
    o.Append("static const uint8_t G1[256] = {").Append(L(Enumerable.Range(0, 256).Select(i => { try { return (int)SpeciesConverter.GetNational1((byte)i); } catch { return 0; } }))).Append("};\n");
    o.Append("static const uint16_t G3[440] = {").Append(L(Enumerable.Range(0, 440).Select(i => { try { return (int)SpeciesConverter.GetNational3((ushort)i); } catch { return 0; } }))).Append("};\n");
    o.Append("typedef struct { const char *n12, *n3, *n4, *n5; uint8_t gender, growth, friendly, hp1, t1, t2, catch1, hp2, a3[2], a4[2], a5[3], hp3, hp4, hp5; } Kind;\nstatic const Kind KIND[650] = {\n");
    for (ushort s = 0; s < 650; s++) {
      string N(byte g) { try { return SpeciesName.GetSpeciesNameGeneration(s, 2, g); } catch { return ""; } }
      var p5 = PersonalTable.B2W2[s]; var p4 = s <= 493 ? PersonalTable.HGSS[s] : null; var p3 = s <= 386 ? PersonalTable.E[s] : null; var p2 = s <= 251 ? PersonalTable.C[s] : null; var p1 = s <= 151 ? PersonalTable.RB[s] : null;
      if (p3 != null && s > 0 && (p3.Gender != p5.Gender || p3.EXPGrowth != p5.EXPGrowth)) Console.WriteLine("differs3 " + s);
      if (p4 != null && s > 0 && (p4.Gender != p5.Gender || p4.EXPGrowth != p5.EXPGrowth)) Console.WriteLine("differs4 " + s);
      if (p2 != null && s > 0 && (p2.Gender != p5.Gender || p2.EXPGrowth != p5.EXPGrowth)) Console.WriteLine("differs2 " + s + " " + p2.Gender + " " + p5.Gender + " " + p2.EXPGrowth + " " + p5.EXPGrowth);
      if (p1 != null && s > 0 && p1.EXPGrowth != p5.EXPGrowth) Console.WriteLine("differs1 " + s);
      o.Append($"{{{Q(s <= 251 ? N(2) : "")},{Q(s <= 386 ? N(3) : "")},{Q(s <= 493 ? N(4) : "")},{Q(N(5))},{p5.Gender},{p5.EXPGrowth},{p5.BaseFriendship},{p1?.HP ?? 0},{p1?.Type1 ?? 0},{p1?.Type2 ?? 0},{p1?.CatchRate ?? 0},{p2?.HP ?? 0},{{{p3?.Ability1 ?? 0},{p3?.Ability2 ?? 0}}},{{{p4?.Ability1 ?? 0},{p4?.Ability2 ?? 0}}},{{{p5.Ability1},{p5.Ability2},{p5.AbilityH}}},{p3?.HP ?? 0},{p4?.HP ?? 0},{p5.HP}}},\n");
    }
    o.Append("};\n");
    var st = GameInfo.GetStrings("en");
    EntityContext[] cx = { EntityContext.Gen1, EntityContext.Gen2, EntityContext.Gen3, EntityContext.Gen4, EntityContext.Gen5 }; int[] mx = { 165, 251, 354, 467, 559 };
    o.Append("static const uint8_t PP[5][560] = {"); for (int g = 0; g < 5; g++) o.Append('{').Append(L(Enumerable.Range(0, mx[g] + 1).Select(m => (int)MoveInfo.GetPP(cx[g], (ushort)m)))).Append("},\n"); o.Append("};\n");
    o.Append("static const char* const MOVE[560] = {").Append(L(Enumerable.Range(0, 560).Select(m => m == 0 ? "\"\"" : Q(st.movelist[m])))).Append("};\n");
    var items = GameInfo.Strings.GetItemStrings(EntityContext.Gen5, GameVersion.B2).ToArray();
    o.Append("static const char* const ITEM[639] = {").Append(L(Enumerable.Range(0, 639).Select(m => m == 0 || m >= items.Length ? "\"\"" : Q(items[m])))).Append("};\n");
    o.Append("static const char* const ABILITY[165] = {").Append(L(Enumerable.Range(0, 165).Select(m => m == 0 ? "\"\"" : Q(st.abilitylist[m])))).Append("};\n");
    o.Append("static const uint16_t ITEM2[256] = {").Append(L(Enumerable.Range(0, 256).Select(m => { var x = ItemConverter.GetItemFuture2((byte)m); return x == 128 ? 0 : x; }))).Append("};\n");
    o.Append("static const uint16_t ITEM3[377] = {").Append(L(Enumerable.Range(0, 377).Select(m => { var x = ItemConverter.GetItemFuture3((ushort)m); return x == 128 ? 0 : (int)x; }))).Append("};\n");
    var asm = typeof(PK3).Assembly.GetType("PKHeX.Core.Legal");
    ushort[] Held(SaveFile s) => s.HeldItems.ToArray();
    void Bits(string n, ushort[] v) { var b = new byte[80]; foreach (var x in v) if (x < 640) b[x >> 3] |= (byte)(1 << (x & 7)); o.Append($"static const uint8_t {n}[80] = {{").Append(L(b)).Append("};\n"); }
    Bits("HELD5", Held(new SAV5B2W2())); Bits("HELD4", Held(new SAV4HGSS())); Bits("HELD3", Held(new SAV3E())); Bits("HELD2", Held(new SAV2()));
    o.Append("static const uint32_t EXP[6][101] = {"); for (byte g = 0; g < 6; g++) o.Append('{').Append(L(Enumerable.Range(0, 101).Select(l => l == 0 ? 0u : Experience.GetEXP((byte)l, g)))).Append("},\n"); o.Append("};\n");
    string C2(Func<string> f) { string s; try { s = f(); } catch { s = ""; } s = s.Length > 2 ? s[..2] : s; return "{" + (s.Length > 0 ? (int)s[0] : 0) + "," + (s.Length > 1 ? (int)s[1] : 0) + "}"; }
    o.Append("static const uint16_t A1[256][2] = {").Append(L(Enumerable.Range(0, 256).Select(b => C2(() => StringConverter1.GetString(new[] { (byte)b, (byte)0x50 }, false))))).Append("};\n");
    o.Append("static const uint16_t A2[256][2] = {").Append(L(Enumerable.Range(0, 256).Select(b => C2(() => StringConverter2.InflateLigatures(StringConverter2.GetString(new[] { (byte)b, (byte)0x50 }, 2), 2))))).Append("};\n");
    o.Append("static const uint16_t A3[2][256] = {{").Append(L(Enumerable.Range(0, 256).Select(b => (int)StringConverter3.GetG3Char((byte)b, 2)))).Append("},\n{").Append(L(Enumerable.Range(0, 256).Select(b => (int)StringConverter3.GetG3Char((byte)b, 1)))).Append("}};\n");
    int top = 0; var t4 = Enumerable.Range(0, 0x1F0).Select(i => (int)StringConverter4Util.ConvertValue2CharG4((ushort)i)).ToArray(); for (int i = 0; i < t4.Length; i++) if (t4[i] != 0) top = i;
    o.Append($"#define A4N {top + 1}\nstatic const uint16_t A4[A4N] = {{").Append(L(t4.Take(top + 1))).Append("};\n");
    // The Pokédex: types, what each comes from, and how, by the Gen 5 rules
    var from = new int[650]; var how = new string[650];
    string How(EvolutionMethod e) {
      string item = e.Argument < items.Length ? items[e.Argument] : ""; string mv = e.Argument < st.movelist.Length ? st.movelist[e.Argument] : ""; string mate = SpeciesName.GetSpeciesNameGeneration(e.Argument < 650 ? e.Argument : (ushort)0, 2, 5);
      return e.Method switch {
        EvolutionType.LevelUpFriendship => "Level up with high friendship", EvolutionType.LevelUpFriendshipMorning => "Level up with high friendship in the day", EvolutionType.LevelUpFriendshipNight => "Level up with high friendship at night",
        EvolutionType.LevelUp => $"Level {e.Level}", EvolutionType.Trade => "Trade", EvolutionType.TradeHeldItem => $"Trade holding {item}", EvolutionType.TradeShelmetKarrablast => "Trade Karrablast for Shelmet",
        EvolutionType.UseItem => $"Use {item}", EvolutionType.UseItemMale => $"Use {item} on a male", EvolutionType.UseItemFemale => $"Use {item} on a female",
        EvolutionType.LevelUpATK => $"Level {e.Level} with Attack above Defense", EvolutionType.LevelUpAeqD => $"Level {e.Level} with Attack equal to Defense", EvolutionType.LevelUpDEF => $"Level {e.Level} with Defense above Attack",
        EvolutionType.LevelUpECl5 or EvolutionType.LevelUpECgeq5 => $"Level {e.Level}, by chance", EvolutionType.LevelUpNinjask => $"Level {e.Level}", EvolutionType.LevelUpShedinja => "Appears when Nincada evolves, with a space in the party and a spare Poké Ball",
        EvolutionType.LevelUpBeauty => "Level up with high Beauty", EvolutionType.LevelUpHeldItemDay => $"Level up holding {item} in the day", EvolutionType.LevelUpHeldItemNight => $"Level up holding {item} at night",
        EvolutionType.LevelUpKnowMove => $"Level up knowing {mv}", EvolutionType.LevelUpWithTeammate => $"Level up with {mate} in the party", EvolutionType.LevelUpMale => $"Level {e.Level}, male", EvolutionType.LevelUpFemale => $"Level {e.Level}, female",
        EvolutionType.LevelUpElectric => "Level up in a magnetic area", EvolutionType.LevelUpForest => "Level up near a Moss Rock", EvolutionType.LevelUpCold => "Level up near an Ice Rock", _ => throw new Exception("no words for " + e.Method) };
    }
    for (ushort s = 1; s < 650; s++) foreach (var e in EvolutionTree.Evolves5.Forward.GetForward(s, 0).Span) if (e.Species is > 0 and < 650) { if (from[e.Species] != 0 && from[e.Species] != s) Console.WriteLine("two parents " + e.Species); from[e.Species] = s; var h = How(e); how[e.Species] = how[e.Species] == null || how[e.Species] == h ? h : how[e.Species] + ", or " + char.ToLower(h[0]) + h[1..]; }
    o.Append("static const char* const TYPE[17] = {").Append(L(Enumerable.Range(0, 17).Select(t => Q(st.types[t])))).Append("};\n");
    o.Append("static const struct { uint16_t from; uint8_t t1, t2; const char* how; } DEX[650] = {\n"); for (int s = 0; s < 650; s++) { var p = PersonalTable.B2W2[s]; o.Append($"{{{from[s]},{p.Type1},{p.Type2},{Q(how[s])}}},\n"); } o.Append("};\n");
    File.WriteAllText(path, o.ToString()); Console.WriteLine(o.Length + " A4N " + (top + 1));
    Console.WriteLine(StringConverter2.GetString(new byte[] { 0xD4, 0x50 }, 2) + " " + st.movelist[57] + " " + items[1] + " " + SpeciesName.GetSpeciesNameGeneration(83, 2, 2));
    foreach (var k in new[] { "Transfer3", "Transfer4", "LinkTrade5", "LinkTrade4" }) { var f = typeof(Locations).GetField(k); Console.WriteLine(k + " " + f?.GetValue(null)); }
  }
}
