`timescale 1ns/1ps
`default_nettype none
module device_replay;
    reg clk = 0, rst_n, peer_drives;
    reg [7:0] ui, peer, expected_host;
    reg expected_low;
    wire [7:0] host, oe, data;
    wire [7:0] bus = peer & (~oe | data);
    tt_um_js_protocol_emulator_resident_pin_rules dut (
        .clk(clk), .rst_n(rst_n), .ena(1'b1), .ui_in(ui), .uo_out(host),
        .uio_in(bus), .uio_out(data), .uio_oe(oe)
    );
    initial begin
        string path;
        integer fd, n, cycles, active;
        reg [26:0] row;
        if (!$value$plusargs("trace=%s", path)) $fatal(1, "Missing trace");
        fd = $fopen(path, "r");
        if (!fd) $fatal(1, "Cannot open %s", path);
        cycles = 0;
        active = 0;
        while ($fscanf(fd, "%d %h", n, row) == 2) begin
            if (n <= 0) $fatal(1, "Bad duration");
            {rst_n, ui, peer, peer_drives, expected_host, expected_low} = row;
            repeat (n) begin
                #5 clk = 1;
                #4;
                if (host !== expected_host || oe !== (expected_low ? 8'h40 : 0) ||
                    (oe & data) !== 0 || (peer_drives && oe != 0))
                    $fatal(1, "cycle %d expected host=%h low=%b, got host=%h oe=%h data=%h",
                           cycles, expected_host, expected_low, host, oe, data);
                cycles++;
                if (expected_low) active++;
                #1 clk = 0;
            end
        end
        if (!$feof(fd) || !active || expected_low) $fatal(1, "Bad or empty trace");
        $display("PASS %s cycles=%0d driven=%0d", path, cycles, active);
        $finish;
    end
endmodule
