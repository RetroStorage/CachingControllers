# Ready to use

Our own programs for the Promise caching cards. **None has been tried on a real card yet.** They need our patched firmware ([Promise ROMs](../README.md#roms-to-burn)) on the card
for drives over 8 GB, and the Windows driver doesn't work without it.

| File | Use | MD5 |
|---|---|---|
| `PCBIOS (27C128).BIN` | BIOS chip, for the cards with a 27C128 | ab6917efbba01b3284c323d900f9c487 |
| `PCBIOS (27C256).BIN` | BIOS chip, for the DC200 | dc7ce984c64f7039da8da16ad51944c5 |
| `CACHESET.COM` | The BIOS's setup, from DOS | b227ce984365e8f4fa1c7b4155d8915e |
| `PCACHE.INF` | Windows 95/98 driver | 7d69ab62c235965417f2fd642fa23af7 |
| `PCACHE.MPD` | Windows 95/98 driver | da80908b9b9635c267d87fd5bbc6919d |

Instructions: [BIOS](../BIOS/README.md), [Windows driver](../Win95/Driver/README.md).
