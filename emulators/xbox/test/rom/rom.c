// A free program for the emulator's tests, in place of a console's own software (which is Microsoft's and not here).
// It sets up the graphics chip, draws by itself or with the chip, and leaves what it found out in the picture's first
// pixels: 0x00C0DE00 | what, then values. Copyright 2026 the Xenith project. GPL-2.0-or-later.
typedef unsigned int u32;
typedef unsigned short u16;
typedef unsigned char u8;
#define REG(at) (*(volatile u32*)(0xfd000000u + (at)))
#define REG8(at) (*(volatile u8*)(0xfd000000u + (at)))
static void outl(u16 port, u32 v) { __asm__ volatile("outl %0, %1" : : "a"(v), "Nd"(port)); }
static void outb(u16 port, u8 v) { __asm__ volatile("outb %0, %1" : : "a"(v), "Nd"(port)); }
static void outw(u16 port, u16 v) { __asm__ volatile("outw %0, %1" : : "a"(v), "Nd"(port)); }
static u8 inb(u16 port) { u8 v; __asm__ volatile("inb %1, %0" : "=a"(v) : "Nd"(port)); return v; }
static u16 inw(u16 port) { u16 v; __asm__ volatile("inw %1, %0" : "=a"(v) : "Nd"(port)); return v; }
static void pci(u32 bus, u32 device, u32 at, u32 v) {
  outl(0xcf8, 0x80000000u | bus << 16 | device << 11 | at);
  outl(0xcfc, v);
}
static void cr(u8 at, u8 v) { REG8(0x6013d4) = at; REG8(0x6013d5) = v; }
static void gr(u8 at, u8 v) { REG8(0x0c03ce) = at; REG8(0x0c03cf) = v; }
static void sr(u8 at, u8 v) { REG8(0x0c03c4) = at; REG8(0x0c03c5) = v; }

enum { W = 640, H = 480, PLAIN = 0x300000, ZETA = 0x700000, COMMANDS = 0x200000 };

// ---- The graphics chip: one channel, one 3D object, commands from memory.
static u32* put;
static void word(u32 v) { *(volatile u32*)put++ = v; }
static void method(u32 at, u32 count) { word(count << 18 | at); }
static void one(u32 at, u32 v) { method(at, 1); word(v); }
static void number(float v) { union { float f; u32 u; } x = {v}; word(x.u); }
static void go(void) {
  if ((u32)put > COMMANDS + 0x40000) {
    word(COMMANDS | 1);  // on from the start
    put = (u32*)COMMANDS;
  }
  REG(0x800040) = (u32)put;
  while (REG(0x800044) != (u32)put) {}
}
static void chip_starts(void) {
  // In the chip's own memory: the table of handles, then a 3D object (handle 1) and all of the memory (handle 2).
  for (u32 i = 0; i < 0x1000; i += 4) REG(0x700000 + 0x10000 + i) = 0;
  REG(0x711000) = 0x97; REG(0x711004) = 0; REG(0x711008) = 0; REG(0x71100c) = 0;
  REG(0x711010) = 0x3d | 1 << 12 | 1 << 13; REG(0x711014) = 0x03ffffff; REG(0x711018) = 3; REG(0x71101c) = 3;
  REG(0x710008) = 1; REG(0x71000c) = 0x80010000 | 0x11000 >> 4;
  REG(0x710010) = 2; REG(0x710014) = 0x80010000 | 0x11010 >> 4;
  REG(0x400144) = 1 << 16;  // the channel is there: 0
  REG(0x400148) = 0;
  REG(0x400720) = 1;
  REG(0x002210) = 0x10000 >> 12 << 4;
  REG(0x002504) = 1;
  REG(0x003204) = 1 << 8;
  REG(0x00322c) = 0x11010 >> 4;
  REG(0x003240) = COMMANDS;
  REG(0x003244) = COMMANDS;
  REG(0x003250) = 1;
  REG(0x003220) = 1;
  REG(0x003200) = 1;
  put = (u32*)COMMANDS;
  one(0, 1);
  one(0x194, 2);
  one(0x198, 2);
  one(0x19c, 2);
  method(0x200, 4); word(W << 16); word(H << 16); word(1 << 8 | 2 << 4 | 8); word(W * 4 << 16 | W * 4);
  one(0x214, ZETA);
  one(0x2c0, (W - 1) << 16);
  one(0x2e0, (H - 1) << 16);
  one(0x358, 0x01010101);
  one(0x308, 0);
  one(0x30c, 0);
  one(0x37c, 0x1d01);  // colours between the vertices' colours
  method(0x394, 2); number(0); number(16777215.0f);
  // Vertices as they are, in points of the picture, with their colour.
  one(0x1e94, 6);
  one(0x1e9c, 0);
  one(0x1ea0, 0);
  method(0xb00, 4); word(0); word(0x0020001b); word(0x0836106c); word(0x2070f800);
  method(0xb00, 4); word(0); word(0x0020061b); word(0x0836106c); word(0x2070f819);
  // The colour goes through.
  one(0x1e60, 1);
  one(0xac0, 0); one(0x260, 0); one(0x1e40, 0); one(0xaa0, 0);
  method(0x288, 2); word(4); word(0x1400);
  one(0x1e70, 0);
  go();
}
static void vertex(float x, float y, u32 colour) {
  one(0x194c, colour);
  method(0x1518, 4); number(x); number(y); number(0); number(1);
}
static void chip_draws(u32 frame) {
  const u32 picture = frame & 1 ? PLAIN + 0x200000 : PLAIN;
  one(0x210, picture);
  one(0x1d8c, 0xffffff00);
  one(0x1d90, 0xff204060);
  one(0x1d98, (W - 1) << 16);
  one(0x1d9c, (H - 1) << 16);
  one(0x1d94, 0xf3);
  one(0x17fc, 5);
  vertex(320, 40, 0xff0000ff);  // red at the top: these are A8B8G8R8
  vertex(600, 440, 0xff00ff00);
  vertex(40, 440, 0xffff0000);
  one(0x17fc, 0);
  one(0x110, 0);
  go();
  REG(0x600800) = picture;
}

// ---- The hard disk (first on the cable) and the disc drive (second), word by word.
static int ready(u8 want) {  // 1 once the drive wants words moved (8) or is just ready (0); 0 for an error or nothing
  for (u32 i = 0; i < 2000000; i++) {
    const u8 now = inb(0x1f7);
    if (!(now & 0x80)) {
      if (now & 0x21) return 0;
      if (!want || now & want) return 1;
    }
  }
  return 0;
}
static u32 words[512];
static int disk(u32 sector, int write) {
  outb(0x1f6, 0xe0 | sector >> 24);
  if (!ready(0)) return 0;
  outb(0x1f2, 1); outb(0x1f3, sector); outb(0x1f4, sector >> 8); outb(0x1f5, sector >> 16);
  outb(0x1f7, write ? 0x30 : 0x20);
  if (!ready(8)) return 0;
  u16* w = (u16*)words;
  for (int i = 0; i < 256; i++) { if (write) outw(0x1f0, w[i]); else w[i] = inw(0x1f0); }
  if (write) { outb(0x1f7, 0xe7); return ready(0); }
  return 1;
}
static int disc(u32 sector) {
  outb(0x1f6, 0xb0);
  for (u32 i = 0; i < 1000; i++) inb(0x1f7);
  outb(0x1f1, 0); outb(0x1f4, 0); outb(0x1f5, 8);
  outb(0x1f7, 0xa0);
  if (!ready(8)) return 0;
  const u8 packet[12] = {0x28, 0, sector >> 24, sector >> 16, sector >> 8, sector, 0, 0, 1};
  for (int i = 0; i < 12; i += 2) outw(0x1f0, packet[i] | packet[i + 1] << 8);
  if (!ready(8)) {  // asked what is wrong, the drive forgets it: a new disc is in it
    outb(0x1f4, 18); outb(0x1f5, 0);
    outb(0x1f7, 0xa0);
    const u16 sense[6] = {3, 0, 18};
    if (ready(8)) for (int i = 0; i < 6; i++) outw(0x1f0, sense[i]);
    if (ready(8)) for (int i = 0; i < 9; i++) inw(0x1f0);
    return 0;
  }
  u16* w = (u16*)words;
  for (int i = 0; i < 1024; i++) w[i] = inw(0x1f0);
  return 1;
}

static float sums(int n) {  // x87 and SSE, the answer known
  float sum = 0;
  for (int i = 1; i <= n; i++) sum += (float)i * 0.5f;
  return sum;
}
static double root(double x) { __asm__("fsqrt" : "+t"(x)); return x; }

void program(void) {
  pci(0, 0x1e, 0x18, 0x00010100);
  pci(0, 0x1e, 0x20, 0xfe70fd00);
  pci(0, 0x1e, 0x24, 0xf7f0f000);
  pci(0, 0x1e, 0x04, 0x00000007);
  pci(1, 0, 0x10, 0xfd000000);
  pci(1, 0, 0x14, 0xf0000008);
  pci(1, 0, 0x04, 0x00000007);
  // 640 by 480, 32 bits.
  cr(0x11, 0);
  cr(0x01, W / 8 - 1);
  cr(0x12, (H - 1) & 0xff);
  cr(0x07, ((H - 1) >> 8 & 1) << 1 | ((H - 1) >> 9 & 1) << 6);
  cr(0x09, 0);
  cr(0x13, (W * 4 / 8) & 0xff);
  cr(0x19, (W * 4 / 8) >> 3 & 0xe0);
  cr(0x28, 3);
  cr(0x39, 0xff);  // not interlaced
  gr(5, 0x40);
  gr(6, 0x05);
  sr(1, 0x01);
  sr(4, 0x0e);
  (void)REG8(0x6013da);
  REG8(0x6013c0) = 0x20;
  REG(0x600800) = PLAIN;

#if defined HOW_chip || defined HOW_break
  // First pictures of its own, then the chip's.
  chip_starts();
  for (u32 frame = 0;; frame++) {
    chip_draws(frame);
#ifdef HOW_break
    if (frame == 20) {
      one(0, 77);  // an object that does not exist: xemu ends itself with an assert
      go();
    }
#endif
    for (volatile u32 i = 0; i < 200000; i++) {}
  }
#endif
  volatile u32* picture = (volatile u32*)PLAIN;
  u8* made = (u8*)0x100000;  // code written while it runs: mov eax, n; ret
  u32 wrong = 0, starts = 0, on_disc = 0;
  if (disk(3000, 0)) {  // how often this disk was started from, kept on it
    starts = words[0] + 1;
    words[0] = starts;
    if (!disk(3000, 1)) starts = 0xbad;
  }
  for (u32 frame = 0;; frame++) {
    for (u32 i = 0; i < 64; i++) {
      u8* f = made + i * 16;
      f[0] = 0xb8;
      *(u32*)(f + 1) = frame * 64 + i;
      f[5] = 0xc3;
      if (((u32(*)(void))f)() != frame * 64 + i) wrong++;
    }
    if (frame % 8 == 0) on_disc = disc(32) ? words[0] : 0;
    if (sums(100) != 2525.0f || root(1522756.0) != 1234.0) wrong++;
    for (u32 y = 0; y < H; y++)
      for (u32 x = y ? 0 : 16; x < W; x++) picture[y * W + x] = (x + frame & 0xff) << 16 | (y & 0xff) << 8 | 0x40;
    picture[0] = 0xc0de01;
    picture[1] = frame & 0xffffff;
    picture[2] = wrong & 0xffffff;
    picture[3] = starts & 0xffffff;
    picture[4] = on_disc & 0xffffff;
  }
}
