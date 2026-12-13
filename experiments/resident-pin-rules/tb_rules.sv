`timescale 1ps/1ps
`default_nettype none
`ifndef RULES_TOP
`define RULES_TOP tt_um_js_protocol_emulator
`endif

module tb_rules;
    parameter bit FIRMWARE_TARGET = 0;
    parameter integer SPI_SELECT_CLOCKS = 6;
    localparam integer TICK = 16666, BITS = 128;
    reg clk = 0, rst_n = 0, measure = 0;
    always #(TICK/2) clk = !clk;
    reg [7:0] ui = 0, gpio = 0;
    integer pad_ps = 0;
    wire [7:0] uo, out, oe, input_pads, output_pads, enable_pads;
    assign #(pad_ps) input_pads = gpio;
    assign #(pad_ps) output_pads = out;
    assign #(pad_ps) enable_pads = oe;

    `RULES_TOP dut (
        .clk(clk), .rst_n(rst_n), .ena(1'b1), .ui_in(ui), .uo_out(uo),
        .uio_in(input_pads), .uio_out(out), .uio_oe(oe)
    );

    task automatic beat(input bit first, input [3:0] data, output [3:0] reply);
        bit request;
        @(negedge clk);
        request = !ui[4];
        ui[5] = first;
        ui[3:0] = data;
        repeat (2) @(negedge clk);
        ui[4] = request;
        wait (uo[4] === request);
        #1;
        reply = uo[3:0];
    endtask

    task automatic write_reg(input [7:0] address, input [31:0] value);
        reg [3:0] ignored;
        beat(1, 1, ignored);
        beat(0, address[3:0], ignored);
        beat(0, address[7:4], ignored);
        for (integer i = 0; i < 8; i++) beat(0, value[4*i+:4], ignored);
    endtask

    task automatic expect_reg(input [7:0] address, input [31:0] expected);
        reg [3:0] ignored, nibble;
        reg [31:0] value;
        beat(1, 0, ignored);
        beat(0, address[3:0], ignored);
        beat(0, address[7:4], ignored);
        for (integer i = 0; i < 8; i++) begin
            beat(0, 0, nibble);
            value[4*i+:4] = nibble;
        end
        if (value !== expected)
            $fatal(1, "Register %h returned %h, expected %h", address, value, expected);
    endtask

    task automatic byte_transfer(input bit writing, input [7:0] address, input [7:0] value);
        reg [3:0] ignored, low, high;
        beat(1, writing ? 4'h3 : 4'h2, ignored);
        beat(0, address[3:0], ignored);
        beat(0, address[7:4], ignored);
        beat(0, value[3:0], low);
        beat(0, value[7:4], high);
        if (!writing && {high, low} !== value)
            $fatal(1, "Byte read of %h returned %h, expected %h", address, {high, low}, value);
    endtask

    task automatic abort_byte_write;
        reg [3:0] ignored;
        beat(1, 4'h3, ignored);
        beat(0, 4'h6, ignored);
        beat(0, 4'h0, ignored);
        beat(0, 4'ha, ignored);
        expect_reg(8'h06, 0); // The new frame aborts the half-written byte.
    endtask

    function automatic [31:0] rule(
        input [1:0] event_id, input [4:0] state, input [4:0] next_state, input [1:0] drive
    );
        rule = {1'b0, 9'h100, drive, next_state, 1'b1, 7'h7f, event_id, state};
    endfunction

    task automatic configure_rules;
        reg [31:0] masked_rule;
        write_reg(8'h02, 32'h08); // Lane 0, GPIO 0 to GPIO 1.
        write_reg(8'h12, 32'h0c); // Lane 1, GPIO 4 to GPIO 5.
        write_reg(8'h08, rule(1, 0, 1, 2));
        write_reg(8'h09, rule(2, 1, 0, 3));
        write_reg(8'h0a, rule(3, 0, 7, 3)); // A timeout would select the wrong state.
        masked_rule = rule(1, 0, 9, 3);
        masked_rule[13:7] = 7'h60;
        write_reg(8'h0f, masked_rule); // Lower priority than the exact rising-edge rule.
        write_reg(8'h20, 32'ha0); // Lane 1, rising edge in state 0.
        write_reg(8'h21, 32'h43); // State 3, drive low.
    endtask

    task automatic collision(input integer phase);
        write_reg(8'h10, 1);
        write_reg(8'h00, 1);
        // The host ACK is returned 1 ps after the edge that started the timer.
        fork
            begin
                #(8*TICK + phase - 1);
                gpio[4] = 1;
                #(TICK);
                gpio[0] = 1;
                #(TICK);
                gpio[0] = 0;
            end
            begin
                #(11*TICK);
                if (oe[1] !== 0 || oe[5] !== 0)
                    $fatal(1, "Pin action occurred before the synchronized event");
                #(TICK);
                if (oe[1] !== 1 || out[1] !== 0 || oe[5] !== 0)
                    $fatal(1, "Edge did not beat timeout while the SRAM read was in flight");
                #(TICK);
                if (oe[1] !== 1 || out[1] !== 1 || oe[5] !== 1 || out[5] !== 0)
                    $fatal(1, "Second edge did not use fresh state or the SRAM action was late");
            end
        join
        expect_reg(8'h01, 32'h05);
        expect_reg(8'h11, 32'h1d);
        expect_reg(8'h04, 2);
        expect_reg(8'h14, 1);
        write_reg(8'h00, 2);
        write_reg(8'h10, 2);
        if (oe !== 0) $fatal(1, "STOP did not release the pins");
        gpio = 0;
    endtask

    task automatic competing_misses;
        write_reg(8'h08, 0);
        write_reg(8'h0f, 0);
        write_reg(8'h03, 0);
        write_reg(8'h20, 32'h20);
        write_reg(8'h21, 32'h44); // Lane 0, rising edge: state 4 and drive low.
        write_reg(8'h10, 1);
        write_reg(8'h00, 1);
        @(negedge clk);
        gpio = 8'h11;
        @(negedge clk);
        gpio[0] = 0; // The second event in a context with a miss is counted as dropped.
        repeat (3) @(posedge clk);
        #1;
        if (oe !== 0) $fatal(1, "Cold result committed before a read completed");
        @(posedge clk);
        #1;
        if (oe !== 8'h02 || out[1] !== 0) $fatal(1, "First cold result was misrouted");
        @(posedge clk);
        #1;
        if (oe !== 8'h22 || out[5] !== 0) $fatal(1, "Second cold result was misrouted");
        expect_reg(8'h01, 32'h25);
        expect_reg(8'h11, 32'h1d);
        expect_reg(8'h04, 32'h00010001);
        expect_reg(8'h14, 1);
    endtask

    task automatic incumbent_program;
        string program_path;
        integer file_id, scanned;
        reg [15:0] word;
        if (!$value$plusargs("program=%s", program_path))
            $fatal(1, "Set +program for the incumbent");
        file_id = $fopen(program_path, "r");
        if (!file_id) $fatal(1, "Cannot open %s", program_path);
        write_reg(8'h20, 2);
        write_reg(8'h42, 0);
        scanned = $fscanf(file_id, "%h", word);
        while (scanned == 1) begin
            write_reg(8'h43, {16'b0, word});
            scanned = $fscanf(file_id, "%h", word);
        end
        if (!$feof(file_id)) $fatal(1, "Invalid program %s", program_path);
        $fclose(file_id);
        write_reg(8'h40, 1);
    endtask

    time output_time [0:2*BITS-1];
    reg output_level [0:2*BITS-1];
    integer output_count = 0;
    localparam time PULSE_MONITOR_DELAY = 1;
    wire pulse_pin;
    // Resolve data and output enable together before counting a physical pin transition.
    assign #(PULSE_MONITOR_DELAY) pulse_pin = oe[1] ? out[1] : 1'bz;
    always @(pulse_pin) begin
        if (measure && pulse_pin !== 1'bz) begin
            if (output_count < 2*BITS) begin
                output_time[output_count] = $time - PULSE_MONITOR_DELAY;
                output_level[output_count] = pulse_pin;
            end
            output_count++;
        end
    end

    function automatic integer symbol_high(input integer half, input integer bit_index);
        symbol_high = half + (((bit_index * 13 + bit_index / 3) % 7) < 3);
    endfunction

    task automatic stream(input integer half, input bit incumbent);
        integer high_clocks, good_bits;
        time first_input;
        if (incumbent)
            incumbent_program();
        else begin
            configure_rules();
            write_reg(8'h00, 1);
        end
        repeat (24) @(negedge clk);
        #1;
        measure = 1;
        first_input = $time;
        for (integer bit_index = 0; bit_index < BITS; bit_index++) begin
            high_clocks = symbol_high(half, bit_index);
            gpio[0] = 1;
            #(TICK * high_clocks);
            gpio[0] = 0;
            #(TICK * (2*half + 1 - high_clocks));
        end
        // Include the final delayed outputs in the matched trace window.
        #(10*TICK);
        measure = 0;
        good_bits = 0;
        if (output_count == 2*BITS) begin
            for (integer i = 0; i < BITS; i++) begin
                if (output_level[2*i] === 0 && output_level[2*i+1] === 1 &&
                    output_time[2*i+1] - output_time[2*i] == TICK*symbol_high(half, i) &&
                    output_time[2*i] - output_time[0] == TICK*i*(2*half+1))
                    good_bits++;
            end
        end
        $display("STREAM half=%0d bits=%0d expected=%0d edges=%0d first_latency_ps=%0d",
                 half, good_bits, BITS, output_count, output_count ? output_time[0] - first_input : 0);
    endtask

    localparam [31:0] SPI_MOSI = 32'h962bc569, SPI_MISO = 32'h64d10be2;
    bit spi_lsb = 0;
    time last_miso_change, min_setup = 64'hffffffffffffffff;
    always @(output_pads[1] or enable_pads[1])
        last_miso_change = $time;

    function automatic integer wire_bit(input integer index);
        wire_bit = spi_lsb ? index ^ 7 : index;
    endfunction

    task automatic sample_miso(
        input integer index, input integer mode, input integer phase, input bit expected
    );
        if (enable_pads[1] !== 1 || output_pads[1] !== expected)
            $fatal(1, "SPI mode %0d phase %0d bit %0d MISO=%b, expected %b",
                   mode, phase, index, output_pads[1], expected);
        if ($time - last_miso_change < min_setup)
            min_setup = $time - last_miso_change;
    endtask

    task automatic transfer_spi_bit(
        input integer mode, input integer phase, input integer half_ps, input integer index,
        input bit mosi_now, mosi_next, expected, kick_other_lane
    );
        if ((enable_pads & 8'h0d) !== 0)
            $fatal(1, "SPI target drove SCK, MOSI or CS");
        if (!mode[0])
            sample_miso(index, mode, phase, expected);
        if (kick_other_lane)
            gpio[4] = 1;
        if (mode[0])
            gpio[2] = mosi_now;
        gpio[0] = !mode[1];
        #(half_ps);
        if (mode[0])
            sample_miso(index, mode, phase, expected);
        gpio[0] = mode[1];
        if (!mode[0])
            gpio[2] = mosi_next;
        #(half_ps);
    endtask

    task automatic deselect_spi;
        gpio[3] = 1;
        #(5*TICK);
        if (enable_pads[1] !== 0)
            $fatal(1, "Target held MISO after deselection");
    endtask

    task automatic spi_frame(
        input integer mode, input integer phase, input integer half_ps, input integer bits,
        input bit other_lane, empty_tx
    );
        @(posedge clk);
        #(phase);
        gpio[2] = SPI_MOSI[wire_bit(31)];
        gpio[3] = 0;
        #(6*TICK);
        for (integer index = 31; index >= 32-bits; index--)
            transfer_spi_bit(mode, phase, half_ps, index, SPI_MOSI[wire_bit(index)],
                             index > 0 ? SPI_MOSI[wire_bit(index-1)] : 1'b0,
                             empty_tx || SPI_MISO[wire_bit(index)], other_lane && index == 31);
        deselect_spi();
    endtask

    task automatic load_spi_rules;
        string program_path;
        integer file_id, scanned;
        reg [7:0] address;
        reg [31:0] value;
        if (!$value$plusargs("spi_program=%s", program_path))
            $fatal(1, "Set +spi_program for an SPI test");
        file_id = $fopen(program_path, "r");
        if (!file_id) $fatal(1, "Cannot open %s", program_path);
        scanned = $fscanf(file_id, "%h %h", address, value);
        while (scanned == 2) begin
            write_reg(address, value);
            scanned = $fscanf(file_id, "%h %h", address, value);
        end
        if (!$feof(file_id)) $fatal(1, "Invalid program %s", program_path);
        $fclose(file_id);
    endtask

    task automatic push_spi_bytes;
        for (integer byte_index = 3; byte_index >= 0; byte_index--)
            write_reg(8'h06, {24'b0, SPI_MISO[byte_index*8+:8]});
    endtask

    task automatic check_spi_bytes;
        for (integer byte_index = 3; byte_index >= 0; byte_index--)
            expect_reg(8'h07, {24'b0, SPI_MOSI[byte_index*8+:8]});
    endtask

    task automatic spi_target(input integer mode, input integer half_ps);
        if (mode < 0 || mode > 3 || half_ps <= 0)
            $fatal(1, "Invalid SPI test configuration");
        gpio[0] = mode[1];
        gpio[3] = 1;
        load_spi_rules();
        write_reg(8'h12, 32'h0c); // GPIO 4 to GPIO 5 on lane 1.
        write_reg(8'h20, 32'ha0);
        write_reg(8'h21, 32'h43); // A cold action on lane 1's rising edge.
        for (integer phase = 0; phase < 16; phase++) begin
            push_spi_bytes();
            expect_reg(8'h06, 4);
            write_reg(8'h10, 1);
            write_reg(8'h00, 1);
            spi_frame(mode, 50 + TICK*phase/16, half_ps, 3, 0, 0);
            expect_reg(8'h06, 4); // A partial byte consumes no TX or RX slot.
            spi_frame(mode, 50 + TICK*phase/16, half_ps, 32, 1, 0);
            expect_reg(8'h06, 32);
            check_spi_bytes();
            expect_reg(8'h06, 0);
            expect_reg(8'h04, 70);
            expect_reg(8'h14, 1);
            if (enable_pads[5] !== 1 || output_pads[5] !== 0)
                $fatal(1, "Concurrent cold action was lost");
            write_reg(8'h10, 2);
            write_reg(8'h00, 2);
            gpio[4] = 0;
        end
        push_spi_bytes();
        write_reg(8'h06, 8'h1a); // An extra TX write must preserve the four queued bytes.
        expect_reg(8'h06, 32'h44);
        write_reg(8'h00, 1);
        spi_frame(mode, TICK/2, half_ps, 32, 0, 0);
        spi_frame(mode, TICK/2, half_ps, 8, 0, 1);
        expect_reg(8'h06, 32'h1e0); // TX underrun and both overflow flags.
        check_spi_bytes();
        expect_reg(8'h07, 0);
        write_reg(8'h00, 2);
        expect_reg(8'h06, 0);
        $display("SPI PASS mode=%0d half_ps=%0d pad_ps=%0d phases=16 min_setup_ps=%0d",
                 mode, half_ps, pad_ps, min_setup);
    endtask

    function automatic [7:0] stream_tx(input integer byte_index);
        stream_tx = 8'h3b ^ (byte_index * 37);
    endfunction

    function automatic [7:0] stream_rx(input integer byte_index);
        stream_rx = 8'hc7 ^ (byte_index * 73);
    endfunction

    task automatic spi_continuous(
        input integer mode, input integer half_ps, input bit short_host, input integer phase_ps
    );
        localparam integer BYTES = 32;
        localparam [7:0] TX = FIRMWARE_TARGET ? 8'h04 : 8'h06;
        localparam [7:0] RX = FIRMWARE_TARGET ? 8'h05 : 8'h07;
        integer clocked_bytes;
        reg [7:0] tx_byte, rx_byte, next_rx_byte;
        time service_start, longest_service;
        clocked_bytes = 0;
        longest_service = 0;
        gpio[0] = mode[1];
        gpio[3] = 1;
        load_spi_rules();
        if (short_host && FIRMWARE_TARGET)
            $fatal(1, "Firmware target expects full-width host frames");
        if (short_host) begin
            abort_byte_write();
            byte_transfer(1, 8'h13, 8'hc9);
            expect_reg(8'h13, 32'h000000c9);
            byte_transfer(0, 8'h13, 8'hc9);
        end
        for (integer index = 0; index < 4; index++)
            write_reg(TX, {24'b0, stream_tx(index)});
        write_reg(8'h00, 1);
        if (FIRMWARE_TARGET)
            repeat (12) @(negedge clk); // Let firmware preload MISO and arm its CS wait.
        fork
            begin
                @(posedge clk);
                #(phase_ps);
                rx_byte = stream_rx(0);
                gpio[2] = rx_byte[wire_bit(7)];
                measure = 1;
                gpio[3] = 0;
                #(SPI_SELECT_CLOCKS*TICK);
                for (integer index = 0; index < BYTES; index++) begin
                    tx_byte = stream_tx(index);
                    rx_byte = stream_rx(index);
                    next_rx_byte = stream_rx(index + 1);
                    for (integer i = 7; i >= 0; i--)
                        transfer_spi_bit(mode, phase_ps, half_ps, index*8 + i, rx_byte[wire_bit(i)],
                                         i > 0 ? rx_byte[wire_bit(i-1)] : next_rx_byte[wire_bit(7)],
                                         tx_byte[wire_bit(i)], 0);
                    clocked_bytes++;
                end
                deselect_spi();
                measure = 0;
            end
            begin
                for (integer index = 0; index < BYTES; index++) begin
                    wait (clocked_bytes > index);
                    service_start = $time;
                    if (short_host) begin
                        byte_transfer(0, 8'h07, stream_rx(index));
                        if (index + 4 < BYTES)
                            byte_transfer(1, 8'h06, stream_tx(index+4));
                    end else begin
                        expect_reg(RX, {24'b0, stream_rx(index)});
                        if (index + 4 < BYTES)
                            write_reg(TX, {24'b0, stream_tx(index+4)});
                    end
                    if ($time - service_start > longest_service)
                        longest_service = $time - service_start;
                end
            end
        join
        if (FIRMWARE_TARGET) begin
            expect_reg(8'h01, 3); // Running, TX space, no unread bytes or fault.
        end else begin
            expect_reg(8'h06, 0);
            expect_reg(8'h04, 16*BYTES);
        end
        write_reg(8'h00, 2);
        $display("SPI STREAM PASS mode=%0d half_ps=%0d pad_ps=%0d bytes=%0d host_service_ps=%0d short=%0d",
                 mode, half_ps, pad_ps, BYTES, longest_service, short_host);
    endtask

    integer half, spi_mode, spi_half_ps;
    string vcd_path;
    initial begin
        if ($value$plusargs("pad_ps=%d", pad_ps) && pad_ps < 0)
            $fatal(1, "Pin delay must be nonnegative");
        if ($value$plusargs("vcd=%s", vcd_path)) begin
            $dumpfile(vcd_path);
            $dumpvars(1, measure);
            $dumpvars(0, dut);
        end
        repeat (6) @(negedge clk);
        rst_n = 1;
        repeat (6) @(negedge clk);
        if ($value$plusargs("spi_mode=%d", spi_mode)) begin
            spi_lsb = $test$plusargs("spi_lsb");
            if (!$value$plusargs("spi_half_ps=%d", spi_half_ps))
                $fatal(1, "Set +spi_half_ps for an SPI test");
            if ($test$plusargs("spi_phase_sweep")) begin
                for (integer phase = 0; phase < 16; phase++)
                    spi_continuous(spi_mode, spi_half_ps, 0, 50 + TICK*phase/16);
                $display("SPI PHASE SWEEP PASS mode=%0d phases=16 select_clocks=%0d", spi_mode, SPI_SELECT_CLOCKS);
            end else if ($test$plusargs("spi_continuous")) begin
                spi_continuous(spi_mode, spi_half_ps, $test$plusargs("short_host"), 50);
            end else begin
                spi_target(spi_mode, spi_half_ps);
            end
        end else if ($value$plusargs("half=%d", half)) begin
            if (half < 1) $fatal(1, "A half interval must be at least one clock");
            stream(half, $test$plusargs("incumbent"));
        end else begin
            configure_rules();
            write_reg(8'h03, 12);
            for (integer phase = 0; phase < 16; phase++)
                collision(50 + TICK*phase/16);
            competing_misses();
            $display("PASS 16 phases, resident feedback, timeout priority, SRAM arbitration, busy drop");
        end
        $finish;
    end

    initial begin
        integer sweep_half;
        if ($test$plusargs("spi_phase_sweep") && $value$plusargs("spi_half_ps=%d", sweep_half))
            #(16*(8_000*TICK + 512*sweep_half));
        else
            #(80_000*TICK);
        $fatal(1, "Test timed out");
    end
endmodule

`default_nettype wire
