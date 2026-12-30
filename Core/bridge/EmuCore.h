// Small C interface between the apps and the engines: mGBA for GB, GBC and GBA, melonDS for DS.
#ifndef EMU_CORE_H
#define EMU_CORE_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct EmuCore EmuCore;

#define EMU_STRIDE 256  // pixels per row in the video buffer
static const uint32_t EMU_A = 1;
static const uint32_t EMU_B = 2;
static const uint32_t EMU_SELECT = 4;
static const uint32_t EMU_START = 8;
static const uint32_t EMU_RIGHT = 16;
static const uint32_t EMU_LEFT = 32;
static const uint32_t EMU_UP = 64;
static const uint32_t EMU_DOWN = 128;
static const uint32_t EMU_R = 256;
static const uint32_t EMU_L = 512;
static const uint32_t EMU_X = 1024;  // DS only
static const uint32_t EMU_Y = 2048;

/// Opens a game straight from its file, zipped or not. The only way to open DS games, which can be 512 MB.
EmuCore* _Nullable emu_open_file(const char* _Nonnull path, const char* _Nonnull savePath, double sampleRate);
/// Reads the first 512 bytes of the game without loading it all. Returns 0 not a game, 1 Game Boy, 2 GBA, 3 DS.
int emu_identify(const char* _Nonnull path, uint8_t* _Nonnull header512);
EmuCore* _Nullable emu_open(const void* _Nonnull rom, size_t size, const char* _Nonnull savePath, double sampleRate);
void emu_close(EmuCore* _Nullable e);
/// DS wireless with one other phone. An experiment: see DSCore.h. Set an identity before opening a game to link it.
typedef void (*EmuAir)(void* _Nullable to, int type, int aid, uint64_t time, const uint8_t* _Nullable data, int size);
void emu_ds_identity(uint32_t id);
void emu_ds_link(EmuCore* _Nonnull e, EmuAir _Nullable send, void* _Nullable to);
void emu_ds_link_in(EmuCore* _Nonnull e, int type, int aid, uint64_t time, const uint8_t* _Nullable data, int size);
void emu_reset(EmuCore* _Nonnull e);
bool emu_is_gba(const EmuCore* _Nonnull e);
bool emu_is_ds(const EmuCore* _Nonnull e);
/// DS touchscreen, 0-255 by 0-191. Thread-safe, like the keys.
void emu_touch(EmuCore* _Nonnull e, bool down, int x, int y);
/// DS microphone noise, for games that ask you to blow, and shutting the lid. Both last for a number of frames.
void emu_blow(EmuCore* _Nonnull e, int frames);
void emu_shut_lid(EmuCore* _Nonnull e, int frames);
/// Writes out any DS save data that hasn't reached the file yet.
void emu_flush(EmuCore* _Nonnull e);
double emu_fps(const EmuCore* _Nonnull e);

/// Thread-safe. Keys are applied at the start of the next frame.
void emu_set_keys(EmuCore* _Nonnull e, uint32_t keys);
/// Runs one frame. When `sound` is false the frame's audio is thrown away (fast-forward).
void emu_run_frame(EmuCore* _Nonnull e, bool sound);
/// Pixels are R,G,B,X bytes, EMU_STRIDE pixels per row. DS games give both screens, top then bottom, as 256x384.
const uint32_t* _Nonnull emu_pixels(const EmuCore* _Nonnull e, unsigned* _Nonnull width, unsigned* _Nonnull height);
/// Thread-safe against emu_run_frame. Fills interleaved-free float channels, padding with silence.
void emu_read_audio(EmuCore* _Nonnull e, float* _Nonnull left, float* _Nonnull right, size_t frames);
size_t emu_audio_buffered(const EmuCore* _Nonnull e);

/// Returns a malloc'd state (free it with emu_free), or NULL.
void* _Nullable emu_save_state(EmuCore* _Nonnull e, size_t* _Nonnull size);
bool emu_load_state(EmuCore* _Nonnull e, const void* _Nonnull data, size_t size);

/// Replaces every active cheat with the contents of an mGBA .cheats file.
/// ROM patches from cheats that are gone are undone. Returns the number of cheats loaded, or -1.
int emu_set_cheats(EmuCore* _Nonnull e, const char* _Nonnull text);
/// How many codes the engine refused in the last emu_set_cheats call.
int emu_cheats_rejected(const EmuCore* _Nonnull e);
uint32_t emu_peek8(EmuCore* _Nonnull e, uint32_t address);

/// Finds the first .gba/.gb/.gbc inside a zip and unpacks it. Returns malloc'd data and the file name.
void* _Nullable emu_unzip_rom(const void* _Nonnull zip, size_t zipSize, size_t* _Nonnull size, char* _Nonnull name, size_t nameSize);
/// Unpacks one raw-deflate chunk, for the DS cheat library.
void* _Nullable emu_inflate(const void* _Nonnull data, size_t size, size_t unpacked);
void emu_free(void* _Nullable p);

// ---- two games joined by a link cable, GB, GBC and GBA ----
// Runs both in step. The same start and the same keys always give the same result, on any phone.
// Not thread-safe, apart from emu_link_read_audio.
typedef struct EmuLink EmuLink;
EmuLink* _Nonnull emu_link_new(double sampleRate);
/// Side 0 is the first player. `save` is the contents of the .sav file. `state` picks up from a save state, or NULL starts at the title screen.
/// `clock` is the time for the game's clock, in seconds: the local time of day read as if it were UTC for GBA, or the real time for GB and GBC.
bool emu_link_load(EmuLink* _Nonnull l, int side, const void* _Nonnull rom, size_t size, const void* _Nullable save, size_t saveSize, const void* _Nullable state, size_t stateSize, int64_t clock);
/// Plugs the cable in. Both games must be for the same kind of console: GB and GBC together, or GBA.
bool emu_link_start(EmuLink* _Nonnull l);
void emu_link_frame(EmuLink* _Nonnull l, uint32_t keys0, uint32_t keys1, bool sound);
const uint32_t* _Nonnull emu_link_pixels(const EmuLink* _Nonnull l, int side, unsigned* _Nonnull width, unsigned* _Nonnull height);
/// Which side you hear.
void emu_link_listen(EmuLink* _Nonnull l, int side);
void emu_link_read_audio(EmuLink* _Nonnull l, float* _Nonnull left, float* _Nonnull right, size_t frames);
double emu_link_fps(const EmuLink* _Nonnull l);
/// Goes up by one each time a save has finished and settled in both games. Nothing is written to disk: the app does that with emu_link_save.
uint32_t emu_link_saves(const EmuLink* _Nonnull l);
/// True while either game is part way through saving.
bool emu_link_saving(const EmuLink* _Nonnull l);
/// The last settled save for one side, malloc'd, or NULL if nothing's been saved yet.
void* _Nullable emu_link_save(EmuLink* _Nonnull l, int side, size_t* _Nonnull size);
void* _Nullable emu_link_state(EmuLink* _Nonnull l, int side, size_t* _Nonnull size);
/// A fingerprint of both games' memory, to check two phones still agree.
uint32_t emu_link_check(EmuLink* _Nonnull l);
uint32_t emu_link_peek8(EmuLink* _Nonnull l, int side, uint32_t address);
void emu_link_close(EmuLink* _Nullable l);

// ---- two phones ----
// The conversation between two phones, whatever carries the bytes. Give it what arrives, send what it hands you.
// GB, GBC and GBA: both phones run both games and swap only key presses. DS: each runs its own game and swaps wireless packets.
// Thread-safe, except that only one thread may call emu_net_frame, emu_net_finish and the link's own functions.
typedef struct EmuNet EmuNet;
enum { EMU_NET_CALLING, EMU_NET_MET, EMU_NET_STARTING, EMU_NET_RUNNING, EMU_NET_ENDED };
enum { EMU_NET_OK, EMU_NET_LEFT, EMU_NET_LOST, EMU_NET_VERSION, EMU_NET_SYSTEM, EMU_NET_NO_GAME, EMU_NET_DRIFT, EMU_NET_REFUSED, EMU_NET_FAILED };
/// `system`: 1 GB or GBC, 2 GBA, 3 DS. `sha1` is 40 hex digits.
EmuNet* _Nonnull emu_net_new(bool host, const char* _Nonnull name, int system, const char* _Nonnull sha1, const char* _Nonnull title);
void emu_net_feed(EmuNet* _Nonnull n, const void* _Nonnull data, size_t size);
/// Waits up to `ms` for something to send. Returns how many bytes it put in `out`, or -1 once there'll never be any more.
int emu_net_take(EmuNet* _Nonnull n, void* _Nonnull out, int max, int ms);
/// The connection broke.
void emu_net_drop(EmuNet* _Nonnull n);
int emu_net_status(EmuNet* _Nonnull n);
int emu_net_reason(EmuNet* _Nonnull n);
/// Once met: 0 the other person's name, 1 their game's title, 2 its sha1.
void emu_net_peer(EmuNet* _Nonnull n, int what, char* _Nonnull out, size_t max);
bool emu_net_peer_paused(EmuNet* _Nonnull n);
/// How long a message takes there and back, in ms.
int emu_net_ping(EmuNet* _Nonnull n);
/// Says yes. For GB and GBA, with your game, your save and where you'd got to, and a copy of their game.
void emu_net_start(EmuNet* _Nonnull n, const void* _Nonnull rom, size_t romSize, const void* _Nullable save, size_t saveSize, const void* _Nullable state, size_t stateSize,
                   const void* _Nonnull theirRom, size_t theirSize, double sampleRate);
/// Says yes, for DS. The game must have been opened after emu_ds_identity.
void emu_net_start_ds(EmuNet* _Nonnull n, EmuCore* _Nonnull ds);
/// Ends it, telling the other phone why.
void emu_net_leave(EmuNet* _Nonnull n, int reason);
/// Runs the next frame. Returns 1 if it ran, 0 if it's still waiting for the other phone (try again shortly), 2 once it's over.
int emu_net_frame(EmuNet* _Nonnull n, uint32_t keys, bool sound);
/// Call often while not calling emu_net_frame.
void emu_net_idle(EmuNet* _Nonnull n, bool paused);
/// The two games, once running. NULL for DS.
EmuLink* _Nullable emu_net_link(EmuNet* _Nonnull n);
int emu_net_side(EmuNet* _Nonnull n);
/// Your save, each time both phones have safely got past a new one. Malloc'd, or NULL if there's nothing new.
void* _Nullable emu_net_save(EmuNet* _Nonnull n, size_t* _Nonnull size);
/// After it's over: lets a save that was under way finish, so a trade is never left half done. Then call emu_net_save.
void emu_net_finish(EmuNet* _Nonnull n);
void emu_net_close(EmuNet* _Nullable n);

// ---- over the internet ----
// A direct, encrypted line to a phone somewhere else, with no server. The host opens one with no invite, and gives its code to the
// other person. They open theirs with it. If that isn't enough to get through, theirs gives a code to send back: emu_wire_reply.
// Thread-safe. None of these wait, except emu_wire_close.
typedef struct EmuWire EmuWire;
enum { EMU_WIRE_PREPARING, EMU_WIRE_READY, EMU_WIRE_CONNECTED };
/// ONLINE: found this phone's address. DOOR: the router let us open a way in. STRICT: this network gives a different way in to everyone, so
/// hosting here only works if the other end is open. SHARED: the address is shared with other customers. SIX: has a newer kind of address too.
enum { EMU_WIRE_ONLINE = 1, EMU_WIRE_DOOR = 2, EMU_WIRE_STRICT = 4, EMU_WIRE_SHARED = 8, EMU_WIRE_SIX = 16 };
/// NULL `invite` to host. `gateway` is the router's address if known, or "". "near" asks nobody outside anything, for tests. NULL if the invite makes no sense.
EmuWire* _Nullable emu_wire_open(const char* _Nullable invite, const char* _Nonnull gateway, int system, const char* _Nonnull name);
int emu_wire_status(EmuWire* _Nonnull w);
int emu_wire_doors(EmuWire* _Nonnull w);
/// The code to send to the other person. Returns its length, 0 while there isn't one yet. It changes if this phone changes network.
int emu_wire_code(EmuWire* _Nonnull w, char* _Nonnull out, size_t max);
/// For the host: what the other person sent back. 1 if it was for this invite, 2 if it was for another, 0 if it makes no sense.
int emu_wire_reply(EmuWire* _Nonnull w, const char* _Nonnull text);
/// Call when the app comes back to the front.
void emu_wire_wake(EmuWire* _Nonnull w);
/// Once connected: carries a conversation. Close the wire before the conversation.
void emu_wire_run(EmuWire* _Nonnull w, EmuNet* _Nonnull n);
void emu_wire_close(EmuWire* _Nullable w);
/// Finds a code anywhere in some text. 0 there's none, 1 an invite, 2 a reply.
int emu_wire_read(const char* _Nonnull text, int* _Nonnull system, char* _Nonnull name, size_t max);

// ---- R4 cheat files (usrcheat.dat) ----
enum { PACK_NOT, PACK_OK, PACK_NO_GAME, PACK_OTHER, PACK_SCRAMBLED };   // OTHER: it has this game, but not this version
/// `head` is the first 512 bytes of the DS game. Gives back lines of text to free: "=name", then that cheat's codes. NULL if there are none.
char* _Nullable cheat_pack(const uint8_t* _Nonnull d, size_t n, const uint8_t* _Nonnull head, int* _Nonnull result);
uint32_t cheat_pack_id(const uint8_t* _Nonnull head);

// ---- the Pokémon bank ----
// Works on a copy of a save, never on the file. Not thread-safe: use one from one thread at a time.
typedef struct Bank Bank;
enum { BANK_RB = 1, BANK_Y, BANK_GS, BANK_C, BANK_RS, BANK_E, BANK_FRLG, BANK_DP, BANK_PT, BANK_HGSS, BANK_BW, BANK_B2W2, BANK_GAMES };
/// One Pokémon, exactly as its generation stores it. Safe to write to a file as it is.
typedef struct BankMon { uint8_t gen, game, flags, spare; uint8_t raw[140]; } BankMon;
typedef struct BankAbout { char trainer[48]; uint32_t tid; int game, gen, boxes, slots, party, current; } BankAbout;
typedef struct BankShow {
	char name[24], nick[48], trainer[48], item[32], nature[12], ability[24], moves[4][24];
	char evolves[24], needs[24];    // what it would become in a trade, or the item it'd have to hold first
	int gen, species, form, level, gender, tid; bool shiny, egg;   // gender: 0 male, 1 female, 2 neither
} BankShow;
/// NULL if this isn't a save it fully understands, which includes most changed games.
Bank* _Nullable bank_open(const uint8_t* _Nonnull save, size_t n);
void bank_close(Bank* _Nullable b);
void bank_about(Bank* _Nonnull b, BankAbout* _Nonnull o);
/// Box -1 is the party. False if the place is empty.
bool bank_get(Bank* _Nonnull b, int box, int slot, BankMon* _Nonnull o);
enum { BANK_DEX_SEEN = 1, BANK_DEX_CAUGHT };
/// What the game's own Pokédex says about each, by national number. Needs room for 650.
void bank_dex(Bank* _Nonnull b, uint8_t* _Nonnull out);
/// A Pokédex page, a line each: name, type, second type, the number it evolves from, how, then the number of each it can evolve into.
/// Returns the generation it first appeared in, or 0 if there's no such number.
int bank_species(int number, char* _Nonnull out, size_t max);
/// Returns the place it went, or -1. Slot -1 finds a space. Adds it to the Pokédex.
int bank_put(Bank* _Nonnull b, int box, int slot, const BankMon* _Nonnull m);
/// False if it's empty, or the last one in the party able to battle.
bool bank_take(Bank* _Nonnull b, int box, int slot);
/// The finished save, the same size as the one opened.
size_t bank_save(Bank* _Nonnull b, uint8_t* _Nonnull out);
void bank_show(const BankMon* _Nonnull m, BankShow* _Nonnull o);
enum { BANK_OK, BANK_BAD, BANK_TOO_FAR, BANK_EGG, BANK_NO_SPECIES, BANK_NO_MOVES, BANK_NO_LETTER, BANK_NO_SHINY };
/// Makes one that fits a game no more than one generation away. `notes` says what it loses or gains, a line each.
int bank_convert(const BankMon* _Nonnull m, int game, int year, int month, int day, BankMon* _Nonnull out, char* _Nonnull notes, size_t max);
bool bank_evolve(BankMon* _Nonnull m);
enum { BANK_TICKET_NO, BANK_TICKET_CAN, BANK_TICKET_HAS, BANK_TICKET_FULL };
/// 0 Eon Ticket, 1 MysticTicket, 2 AuroraTicket, 3 Old Sea Map, 4 the GS Ball in Crystal
int bank_ticket(Bank* _Nonnull b, int which, bool give);
/// Gen 5's version number: 20 White, 21 Black, 22 White 2, 23 Black 2. 0 for other games.
int bank_version(Bank* _Nonnull b);
/// The Wonder Cards in the game's Mystery Gift. Returns how many it can hold (3 or 12), or 0 if it hasn't got one.
/// A line for each place: 0 if it's empty, 1 waiting to be collected or 2 collected, then the card's title.
int bank_gifts(Bank* _Nonnull b, char* _Nonnull out, size_t max);
enum { BANK_GIFT_BAD, BANK_GIFT_OK, BANK_GIFT_GAME, BANK_GIFT_FULL, BANK_GIFT_HAS };
/// Puts a Wonder Card file in the game's Mystery Gift, ready to collect from the delivery person. `day` is days since the start of 2000.
int bank_gift(Bank* _Nonnull b, const uint8_t* _Nonnull d, size_t n, int day);
bool bank_gift_remove(Bank* _Nonnull b, int place);
enum { BANK_CARD_BAD, BANK_CARD_OK, BANK_CARD_ITEM, BANK_CARD_EGG };
/// A Wonder Card file or a single Pokémon's file.
int bank_file(const uint8_t* _Nonnull d, size_t n, uint32_t seed, int year, int month, int day, BankMon* _Nonnull o, char* _Nonnull title, size_t max);
/// The same facts as bank_show, a line each: name, nickname, trainer, item, nature, ability, four moves, what a trade makes it, what it needs
/// to hold for that, generation, number, level, gender, trainer number, shiny, egg.
void bank_text(const BankMon* _Nonnull m, char* _Nonnull o, size_t max);
const char* _Nonnull bank_why(int result);
const char* _Nonnull bank_game(int game);
#endif
