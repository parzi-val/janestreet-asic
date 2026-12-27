`timescale 1ps/1ps
`default_nettype none

`ifndef REACTIVE_TOP
`define REACTIVE_TOP tt_um_js_protocol_emulator
`endif

module tb_usb_reply;
    localparam integer TICK = 16666, BIT_TICKS = 40;
    localparam [7:0] OWNERSHIP = 8'h20, STREAM = 8'h00, REACTION = 8'h40, EVENT = 8'h45;
    localparam [1:0] J = 2'b01, K = 2'b10, SE0 = 2'b00;
    localparam [7:0] IN_PID = 8'h69;
    // SYNC followed by the NRZI-encoded NAK PID.
    localparam [15:0] NAK_SYMBOLS = 16'b1010101100111001;

    reg clk = 0;
    always #(TICK/2) clk = !clk;

    reg rst_n = 0;
    reg [7:0] ui = 0;
    wire [7:0] uo, out, oe;
    tri [7:0] pins;
    reg [7:0] peer_enable = 0, peer_out = 0;
    genvar i;
    generate for (i=0; i<8; i++) begin : wire_connections
        assign pins[i] = oe[i] ? out[i] : 1'bz;
        assign pins[i] = peer_enable[i] ? peer_out[i] : 1'bz;
    end endgenerate

    `REACTIVE_TOP dut (
        .clk(clk), .rst_n(rst_n), .ena(1'b1), .ui_in(ui), .uo_out(uo),
        .uio_in(pins), .uio_out(out), .uio_oe(oe)
    );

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

    task automatic raw_write_reg(input [7:0] address, input [31:0] data);
        reg [3:0] unused;
        beat(1, 1, unused);
        beat(0, address[3:0], unused);
        beat(0, address[7:4], unused);
        for (integer j=0; j<8; j++) beat(0, data[4*j+:4], unused);
    endtask

    task automatic raw_read_reg(input [7:0] address, output [31:0] data);
        reg [3:0] unused, nibble;
        beat(1, 0, unused);
        beat(0, address[3:0], unused);
        beat(0, address[7:4], unused);
        for (integer j=0; j<8; j++) begin
            beat(0, 0, nibble);
            data[4*j+:4] = nibble;
        end
    endtask

    `include "evaluation/demo_host.svh"

    task automatic load_program(input string path, input [7:0] base);
        integer handle, got, words;
        reg [31:0] word;
        handle = $fopen(path, "r");
        if (!handle) $fatal(1, "Cannot open program %s", path);
        write_reg(base+2, 0);
        words = 0;
        got = $fscanf(handle, "%h", word);
        while (got == 1) begin
            write_reg(base+3, word);
            words++;
            got = $fscanf(handle, "%h", word);
        end
        if (!words || !$feof(handle)) $fatal(1, "Bad program file %s", path);
        $fclose(handle);
    endtask

    pullup(pins[0]);
    for (genvar p=1; p<8; p++) pulldown(pins[p]);

    time bit_period, host_eop_end, turn_around, nominal_eop;
    time minimum_reply = 260*TICK, maximum_reply = 0;
    string receive_program, nak_program;
    reg [1:0] symbol;
    integer replies = 0;
    integer tests_run = 0, fault_reports = 0;
    integer rate_ppm = 0, valid_eop_ps = 0;
    integer case_count, reply_case;
    reg [10:0] reply_target;
    bit autonomous;
    reg [31:0] report;

    task automatic send_bit(input bit payload_bit);
        if (!payload_bit) symbol = ~symbol;
        peer_out[1:0] = symbol;
        #(bit_period);
    endtask

    task automatic send_token(
        input reg [7:0] pid, input reg [15:0] token_data, input time se0_duration, input integer payload_bits
    );
        reg [23:0] payload;
        bit value;
        integer ones;
        symbol = J;
        peer_out[1:0] = symbol;
        peer_enable[1:0] = 2'b11;
        for (integer j=0; j<7; j++) send_bit(0);
        send_bit(1);
        ones = 1;
        payload = {token_data, pid};
        for (integer j=0; j<payload_bits; j++) begin
            value = j < 24 && payload[j];
            send_bit(value);
            ones = value ? ones + 1 : 0;
            if (ones == 6) begin
                send_bit(0);
                ones = 0;
            end
        end
        peer_out[1:0] = SE0;
        #(se0_duration);
        peer_out[1:0] = J;
        host_eop_end = $time;
        #(bit_period);
        peer_enable[1:0] = 2'b00;
    endtask

    always @(posedge oe[0]) begin : check_nak
        reg [1:0] expected;
        turn_around = $time - host_eop_end;
        if (turn_around < 80*TICK || turn_around > 260*TICK)
            $fatal(1, "NAK turnaround was %0d ps", turn_around);
        if (turn_around > maximum_reply) maximum_reply = turn_around;
        if (turn_around < minimum_reply) minimum_reply = turn_around;

        for (integer symbol_index=0; symbol_index<19; symbol_index++) begin
            if (symbol_index < 16)
                expected = NAK_SYMBOLS[15-symbol_index] ? K : J;
            else
                expected = symbol_index == 18 ? J : SE0;
            repeat (BIT_TICKS) begin
                @(negedge clk);
                if (pins[1:0] !== expected || oe[1:0] !== 2'b11)
                    $fatal(1, "Bad NAK symbol %0d. Expected %b, pads=%b OE=%b",
                           symbol_index, expected, pins[1:0], oe[1:0]);
            end
        end
        @(negedge clk);
        if (oe[1:0] !== 0 || pins[1:0] !== J)
            $fatal(1, "Driver did not release after the J bit");
        replies++;
    end

    always @(oe or peer_enable)
        if ((oe[1:0] & peer_enable[1:0]) != 0)
            $fatal(1, "Host and device drove the pair simultaneously");

    initial begin
        #50_000_000_000;
        $fatal(1, "USB pin test timed out");
    end

    initial begin
        autonomous = $test$plusargs("autonomous_usb");
        if (!autonomous && (!$value$plusargs("receive=%s", receive_program) ||
            !$value$plusargs("nak=%s", nak_program)))
            $fatal(1, "Pass both assembled firmware images");
        if ($value$plusargs("ppm=%d", rate_ppm)) ;
        bit_period = (real'(TICK) * BIT_TICKS) / (1.0 + real'(rate_ppm) / 1_000_000.0);
        if ($value$plusargs("valid_eop_ps=%d", valid_eop_ps) && valid_eop_ps <= 0)
            $fatal(1, "Valid EOP duration must be positive");
        nominal_eop = valid_eop_ps ? time'(valid_eop_ps) : bit_period * 2;
        case_count = autonomous || $test$plusargs("edge_rx") ? 8 : 6;
        if (autonomous && $test$plusargs("reply_stuffed_token")) begin
            reply_case = 4;
            reply_target = 11'h7ff;
        end else begin
            reply_case = $test$plusargs("reply_address_1") ? 3 : 0;
            reply_target = reply_case == 3 ? 11'd1 : 11'd0;
        end

        repeat (10) @(negedge clk);
        rst_n = 1;
        repeat (10) @(negedge clk);
        if (autonomous) begin
            write_reg(8'h38, 3);
            read_reg(8'h38, report);
            if (report !== 3) $fatal(1, "USB mode was unavailable");
            write_reg(8'h42, {21'b0, reply_target});
            write_reg(8'h40, 1);
            write_reg(8'h38, 0);
            read_reg(8'h38, report);
            if (report !== 3) $fatal(1, "Changed ownership while USB was running");
            write_reg(8'h42, {21'b0, ~reply_target});
            read_reg(8'h42, report);
            if (report !== {21'b0, reply_target})
                $fatal(1, "Changed address while USB was running");
        end else begin
            write_reg(OWNERSHIP, 4);
            if ($test$plusargs("edge_rx")) begin
                write_reg(8'h25, 32'h00782828); // 40 clocks per bit, 40–120 clocks for the delimiter.
                write_reg(8'h24, 32'h00000107); // Synchronized GPIO 1:0, J=01, edge alignment enabled.
            end
            load_program(nak_program, STREAM);
            load_program(receive_program, REACTION);
            write_reg(STREAM, 1);
            write_reg(REACTION, 1);
        end

        for (integer phase=0; phase<16; phase++) begin
            for (integer test_case=0; test_case<case_count; test_case++) begin
                repeat (30) @(negedge clk);
                #(phase*TICK/16);
                case (test_case)
                    0: send_token(IN_PID, 16'h1000, nominal_eop, 24); // Address 0, endpoint 0.
                    1: send_token(IN_PID, 16'h9000, nominal_eop, 24); // Bad CRC.
                    2: send_token(8'h68, 16'h1000, nominal_eop, 24);  // Bad PID.
                    3: send_token(IN_PID, 16'he801, nominal_eop, 24); // Address 1, endpoint 0.
                    4: send_token(IN_PID, 16'h47ff, nominal_eop, 24); // Address 127, endpoint 15, with stuffing.
                    5: send_token(IN_PID, 16'h1000, 200_000, 24);     // Short, invalid EOP.
                    6: send_token(IN_PID, 16'h1000, nominal_eop, 16); // Truncated token data.
                    7: send_token(IN_PID, 16'h1000, nominal_eop, 25); // Extra data before EOP.
                endcase
                repeat (1100) @(negedge clk);
                if (replies != phase + (test_case >= reply_case))
                    $fatal(1, "Unexpected response count at phase %0d, case %0d", phase, test_case);
                tests_run++;
            end
            if (!autonomous) begin
                // Drain the reports after the packet group. Wire timing uses the firmware alone.
                for (integer test_case=0; test_case<case_count; test_case++) begin
                    read_reg(EVENT, report);
                    if (report[19:16] !==
                        (test_case==0 || test_case==3 || test_case==4 ? 4'h1 : 4'h2))
                        $fatal(1, "Unexpected report at phase %0d, case %0d. Got %h",
                               phase, test_case, report);
                    if (report[19:16] == 4'h2) fault_reports++;
                end
                if (case_count == 8) begin
                    read_reg(8'h46, report);
                    if (report !== 0) $fatal(1, "Firmware overflowed the report queue");
                end
            end
        end
        if (autonomous) begin
            read_reg(8'h45, report);
            if (report !== {16'd80, 16'd16})
                $fatal(1, "Unexpected USB counters %h", report);
            fault_reports = report[31:16];
            write_reg(8'h40, 2);
            write_reg(8'h38, 0);
            read_reg(8'h38, report);
            if (report !== 0 || oe !== 0)
                $fatal(1, "USB STOP did not release mode or pins");
        end
        $display("PASS low-speed IN/NAK at %0d ppm. %0d packets, %0d replies, %0d malformed packets rejected",
                 rate_ppm, tests_run, replies, fault_reports);
        $display("Turnaround range %0d–%0d ps", minimum_reply, maximum_reply);
        $finish;
    end
endmodule

`default_nettype wire
