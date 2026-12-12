# Shifter physical verification

The delivered 8×4 IHP SG13CMOS5L layout was routed at 60 MHz with LibreLane 3.1.0rc1 and Tiny Tapeout's PDK revision `e73adb4045731ddec21634146d536380057f6a26`. The two builds used Tiny Tapeout support-tools revision `a329b99ef7e38e8c7953c06e2a02fb94bf67dbdd`.

| Check | Delivered layout |
|---|---|
| Worst extracted setup slack across three corners | +6.835 ns |
| Worst extracted hold slack across three corners | +0.106 ns |
| Detailed-route violations | 0 |
| Antenna-violating nets | 0 |
| Layout versus schematic | Netgen matched both circuits uniquely |
| Power connectivity | OpenROAD reported all VPWR and VGND shapes connected |
| Tiny Tapeout precheck | 10 of 10 checks passed locally |
| Routed functional simulation | 18 standard cases and four 10 MHz SPI bursts passed |

The delivered GDS SHA-256 is `d18f5abe42dfb480052b2eaf174e2338c986b9eb96e40d15ce8a5453a8ac8ac9`. The precheck harness read the saved zero-violation SG13CMOS5L rule-deck report from the original run for this same GDS. The other precheck steps completed on a second invocation. The local KLayout CLI was 0.30.0 and the report reader was 0.30.14. The package contains the raw DRC report, precheck result, timing metrics, and LVS report.

The independent CPU-only Modal build produced a different routed layout. It cleared LVS, gave +7.479 ns setup and +0.091 ns hold at the same clock, and passed the routed simulations. The Modal sandbox ended before its precheck reported a result, so the package uses the locally prechecked layout. The standalone Magic DRC jobs also ended without a summary. The completed Tiny Tapeout precheck used the IHP KLayout rule deck.

Routed functional simulation is zero-delay and uses the IHP cell models for the selected PDK. Extracted static timing separately accounts for routed interconnect. These checks cover simulations and the layout. Board measurements require fabricated silicon.
