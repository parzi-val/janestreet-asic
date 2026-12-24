`timescale 1ns/1ps
`default_nettype none

`ifndef REACTIVE_TOP
`define REACTIVE_TOP tt_um_js_protocol_emulator
`endif

module tb_rc5;
    parameter integer CLOCK_HZ = 60_000_000;
    localparam integer TICK = 10;
    reg clk = 0;
    always #(TICK/2) clk = !clk;

    reg rst_n = 0;
    reg [7:0] ui = 0;
    reg envelope = 1;
    wire [7:0] uo, out, oe;
    wire [7:0] pins = {1'b1, envelope, 6'b111111};

    `REACTIVE_TOP dut (
        .clk(clk), .rst_n(rst_n), .ena(1'b1), .ui_in(ui), .uo_out(uo),
        .uio_in(pins), .uio_out(out), .uio_oe(oe)
    );

    always @(oe)
        if (rst_n && oe !== 8'h00) $fatal(1, "Unexpected pad drive %h", oe);

    function automatic time delay_us(input integer usec);
        delay_us = TICK * ((longint'(CLOCK_HZ) * usec + 999_999) / 1_000_000);
    endfunction

    // The public host interface transfers each word least-significant nibble first.
    task automatic beat(input bit start, input [3:0] data, output [3:0] response);
        bit request;
        @(negedge clk);
        request = !ui[4];
        ui[5] = start;
        ui[3:0] = data;
        repeat (2) @(negedge clk);
        ui[4] = request;
        wait (uo[4] === request);
        #1;
        response = uo[3:0];
    endtask

    task automatic host_access(input bit wr, input [7:0] address,
                               input [31:0] data, output [31:0] result);
        reg [3:0] response;
        beat(1, {3'b000, wr}, response);
        beat(0, address[3:0], response);
        beat(0, address[7:4], response);
        for (integer j = 0; j < 8; j++) begin
            beat(0, data[4*j+:4], response);
            result[4*j+:4] = response;
        end
    endtask

    task automatic raw_write_reg(input [7:0] address, input [31:0] data);
        reg [31:0] unused;
        host_access(1, address, data, unused);
    endtask

    task automatic raw_read_reg(input [7:0] address, output [31:0] data);
        host_access(0, address, 0, data);
    endtask

    `include "evaluation/demo_host.svh"

`ifdef RESIDENT_RC5
    bit polling;
    task automatic load_program(input string path);
        integer handle;
        reg [7:0] address;
        reg [31:0] data;
        handle = $fopen(path, "r");
        if (!handle) $fatal(1, "Cannot open program");
        while ($fscanf(handle, "%h %h", address, data) == 2)
            write_reg(address, data);
        $fclose(handle);
        polling = 1;
    endtask

    initial begin
        reg [31:0] data;
        wait (polling);
        while (polling) begin
            read_reg(1, data);
            $display("STATUS %0d %0d", $time / delay_us(1), data);
            #(delay_us(100));
        end
    end
`else
    task automatic load_program(input string path);
        integer handle, got, words;
        reg [31:0] word;
        handle = $fopen(path, "r");
        if (!handle) $fatal(1, "Cannot open program %s", path);
        write_reg(8'h42, 0);
        words = 0;
        got = $fscanf(handle, "%h", word);
        while (got == 1) begin
            write_reg(8'h43, word);
            words++;
            got = $fscanf(handle, "%h", word);
        end
        if (!words || !$feof(handle)) $fatal(1, "Invalid program %s", path);
        $fclose(handle);
        write_reg(8'h40, 1);
        $display("Loaded %0d words through host pins", words);
    endtask

`endif
    // Generate RC-5 directly from the spec's two half-symbol levels.
    // corrupt_bit numbers the first transmitted bit as zero. A missing midpoint
    // holds the first level through both halves of that bit.
    task automatic send_frame(input [13:0] frame, input integer half_us,
                              input integer corrupt_bit);
        @(negedge clk);
        #2;
        for (integer j = 13; j >= 0; j--) begin
            envelope = frame[j];
            #(delay_us(half_us));
            if (13-j != corrupt_bit) envelope = !frame[j];
            #(delay_us(half_us));
        end
        envelope = 1;
    endtask

    task automatic check_frame(input [3:0] tag, input [13:0] frame,
                               input bit check_payload);
        reg [31:0] data;
        read_reg(8'h45, data);
        if (data[31:16] !== {12'b0,tag} || (check_payload && data[15:0] !== {2'b0,frame}))
            $fatal(1, "Expected tag %h and frame %h, received %h", tag, frame, data);
    endtask

    localparam [13:0] STANDARD = {2'b11, 1'b0, 5'h1a, 6'h29};
    localparam [13:0] TOGGLED = {2'b11, 1'b1, 5'h1a, 6'h29};
    localparam [13:0] EXTENDED = {2'b10, 1'b1, 5'h03, 6'h12};

    initial begin
        string path;
        reg [31:0] status;
        if (!$value$plusargs("program=%s", path)) $fatal(1, "Specify +program=PATH");
        repeat (8) @(negedge clk);
        rst_n = 1;
        load_program(path);
        #(delay_us(3000));
        send_frame(STANDARD, 889, -1);
        #(delay_us(3000));
        send_frame(TOGGLED, 870, -1);
        #(delay_us(3000));
        send_frame(STANDARD, 889, 7);
        #(delay_us(3000));
        send_frame(EXTENDED, 910, -1);
        #(delay_us(3000));

`ifdef RESIDENT_RC5
        polling = 0;
        #(delay_us(120));
        read_reg(4, status);
        if (status[31:16] !== 0 || !status[15:0]) $fatal(1, "Lane drops or no events");
        $display("Resident trace complete");
`else
        read_reg(8'h41, status);
        if (status !== 32'h43)
            $fatal(1, "Expected four reports, running receiver and no fault, status=%h", status);
        check_frame(9, STANDARD, 1);
        check_frame(9, TOGGLED, 1);
        check_frame(10, 0, 0);
        check_frame(9, EXTENDED, 1);
        read_reg(8'h41, status);
        if (status !== 32'h01) $fatal(1, "Unexpected report or fault, status=%h", status);
        read_reg(8'h46, status);
        if (status !== 0) $fatal(1, "Dropped reports %0d", status);
        $display("PASS RC-5 core=%0d Hz accepted=%04h,%04h,%04h malformed=1",
                 CLOCK_HZ, STANDARD, TOGGLED, EXTENDED);
`endif
        $finish;
    end

    initial begin
        #(delay_us(150000));
        $fatal(1, "RC-5 test timed out");
    end
endmodule
