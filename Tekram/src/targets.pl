# The original images. chip = the emulator's -k number. buf = places that use V_BUF.
our %T = (
    DC600CF  => { md5 => 'e66a9a44789f3be0c8d70839d4787a2b', name => 'Tekram DC-600CF/CD V2.09', img => 'Origonal/tekram-dc-600cf/DC600CF.FRM', out => 'DC-600CF_LBA', ver => '2.10', chip => 0, buf => 6, ram => 0x68 },
    DC600C   => { md5 => 'a78b1388f42e3eaf49019006ed003c72', name => 'Tekram DC-600C V2.02', img => 'Origonal/tekram-dc-600c/Tekram_DC600C_202.bin', out => 'DC-600C_LBA', ver => '2.10', chip => 0, buf => 15, ram => 0x68 },
    DC680CD  => { md5 => '2e67bc543a3919e5e83ff65fba0789e0', name => 'BusLogic BT-410A V2.05', img => 'Origonal/buslogic-bt-410cd/Buslogic BT-410a BIOS v2.05.BIN', out => 'DC-680CD_LBA', ver => '2.10', chip => 1, buf => 15, ram => 0x68 },
    DC680T   => { name => 'Tekram DC-680T V2.02', even => 'Origonal/tekram-dc-680t-2.02/2 (U28) V2_02.BIN', odd => 'Origonal/tekram-dc-680t-2.02/3 (U26) V2_02.BIN', out => 'DC-680T_LBA', ver => '2.10', chip => 2, buf => 0 },
);
1;
