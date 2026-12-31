`timescale 1ns/1ps
`default_nettype none

`ifndef REACTIVE_TOP
`define REACTIVE_TOP tt_um_js_protocol_emulator
`endif

module tb_reactive;
    parameter integer CLOCK_HZ = 60_000_000;
    localparam integer TICK = 10;
    localparam [7:0] CONTROL = 8'h40, STATUS = 8'h41, EVENT = 8'h45,
                     DROPPED = 8'h46, STAMP = 8'h48, CLOCK_READ = 8'h49;
    reg clk = 0;
    always #(TICK/2) clk = !clk;
    integer cycle = 0;
    always @(posedge clk) cycle <= cycle + 1;

    reg rst_n = 0;
    reg [7:0] ui = 0;
    wire [7:0] uo, out, oe;
    tri1 [7:0] pins;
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

    function automatic integer ticks_us(input integer usec);
        ticks_us = integer'((longint'(CLOCK_HZ) * usec + 999_999) / 1_000_000);
    endfunction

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

    integer first_read_cycle;
    task automatic raw_read_reg(input [7:0] address, output [31:0] data);
        reg [3:0] unused, nibble;
        beat(1, 0, unused);
        beat(0, address[3:0], unused);
        beat(0, address[7:4], unused);
        for (integer j=0; j<8; j++) begin
            beat(0, 0, nibble);
            if (j == 0) first_read_cycle = cycle;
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

    task automatic next_event(output [31:0] event_word, output [15:0] event_tick);
        reg [31:0] status, stamp;
        read_reg(STATUS, status);
        if (status[2] !== 1'b0 || status[1] !== 1'b1)
            $fatal(1, "Expected event without engine fault, status=%x", status);
        read_reg(EVENT, event_word);
        read_reg(STAMP, stamp);
        event_tick = stamp[15:0];
    endtask

    task automatic check_event(input [3:0] tag, input [15:0] data, output [15:0] event_tick);
        reg [31:0] item;
        next_event(item, event_tick);
        if (item !== {12'h0, tag, data})
            $fatal(1, "Unexpected event %05x, expected %01x%04x", item[19:0], tag, data);
    endtask

    task automatic check_empty;
        reg [31:0] status;
        read_reg(STATUS, status);
        if (status[2:1] !== 0) $fatal(1, "Unexpected event or core fault, status=%x", status);
        read_reg(DROPPED, status);
        if (status !== 0) $fatal(1, "Unexpectedly dropped %0d events", status);
    endtask

    function automatic [7:0] crc_step(input [7:0] current, input [7:0] data);
        reg [7:0] msb_crc;
        for (integer j=0; j<8; j++) msb_crc[j] = current[7-j];
        for (integer j=0; j<8; j++)
            msb_crc = {msb_crc[6:0], 1'b0} ^ ((msb_crc[7] ^ data[j]) ? 8'h31 : 8'h00);
        for (integer j=0; j<8; j++) crc_step[j] = msb_crc[7-j];
    endfunction

    task automatic uart_byte(input [7:0] data, input integer period, input bit malformed_sync,
                             input realtime rise_delay);
        realtime shift;
        peer_out[6] = 0;
        #(TICK*period);
        for (integer j=0; j<8; j++) begin
            shift = data[j] && !peer_out[6] ? rise_delay : 0.0;
            #(shift);
            peer_out[6] = data[j];
            #(TICK * (period + ((malformed_sync && j==3) ? period/4 : 0)) - shift);
        end
        shift = peer_out[6] ? 0.0 : rise_delay;
        #(shift);
        peer_out[6] = 1;
        #(TICK*period*2 - shift);
    endtask

    task automatic send_frame(input [7:0] seq, input [7:0] payload,
                              input integer period, input bit corrupt_crc, input bit bad_sync,
                              output integer training_cycle,
                              input integer rise_ns = 0, input integer phase = 2);
        reg [7:0] crc;
        realtime rise_delay;
        // Logical clocks use CLOCK_HZ while the simulation clock uses TICK ns.
        rise_delay = rise_ns * (TICK * 1.0 * CLOCK_HZ / 1_000_000_000);
        @(negedge clk);
        #(phase);
        peer_out[6] = 0;
        #(TICK*ticks_us(180) + rise_delay);
        peer_out[6] = 1;
        #(TICK*period*2 - rise_delay);
        training_cycle = cycle;
        uart_byte(8'h55, period, bad_sync, rise_delay);
        uart_byte(seq, period, 0, rise_delay);
        uart_byte(payload, period, 0, rise_delay);
        crc = crc_step(crc_step(8'h00, seq), payload);
        uart_byte(crc ^ (corrupt_crc ? 8'h01 : 8'h00), period, 0, rise_delay);
    endtask

    task automatic fault_sequence(input integer old_period, new_period, output integer changed_cycle);
        integer other_cycle;
            send_frame(8'hfe, 8'ha1, old_period, 0, 0, other_cycle);
            send_frame(8'hff, 8'h55, old_period, 1, 0, other_cycle);
            send_frame(8'h01, 8'h92, new_period, 0, 0, changed_cycle);
            send_frame(8'h01, 8'haf, new_period, 0, 0, other_cycle);
            #(TICK*ticks_us(955));
    endtask

    task automatic adaptive_test(input bit fixed_rate, input bit malformed_only);
        reg [31:0] snapshot, item, status;
        reg [15:0] stamp;
        integer offset, other_cycle, changed_cycle, latency, deliveries, wrong_rate_faults;
        integer old_period, new_period;
        reg [7:0] corrupt_crc;
        old_period = ticks_us(8);
        new_period = ticks_us(4);
        peer_enable[6] = 1;
        peer_out[6] = 1;
        write_reg(CONTROL, 1);
        read_reg(CLOCK_READ, snapshot);
        offset = integer'(snapshot[15:0]) - first_read_cycle;

        if (malformed_only) begin
            send_frame(8'h71, 8'h3c, old_period, 0, 1, other_cycle);
            send_frame(8'h72, 8'hc8, new_period, 0, 0, changed_cycle);
            check_event(5, 1, stamp);
            check_event(1, 16'(new_period), stamp);
            check_event(2, 16'h72c8, stamp);
            check_empty();
        end else begin
            // The host does not service the event FIFO or write configuration
            // during the complete fault sequence, including the baud change.
            fault_sequence(old_period, new_period, changed_cycle);
            if (fixed_rate) begin
                deliveries = 0;
                wrong_rate_faults = 0;
                read_reg(STATUS, status);
                while (status[1]) begin
                    next_event(item, stamp);
                    if (item[19:16] == 2) begin
                        deliveries++;
                        if (item[15:0] !== 16'hfea1)
                            $fatal(1, "The fixed-rate control accepted an unexpected frame: %x", item);
                    end
                    if (item[19:16] == 4 || item[19:16] == 5) wrong_rate_faults++;
                    read_reg(STATUS, status);
                end
                if (deliveries != 1 || wrong_rate_faults < 2)
                    $fatal(1, "Unexpected fixed-rate control outcome");
                check_empty();
                $display("METRIC fixed delivered=%0d false_delivery=0", deliveries);
            end else begin
                check_event(1, 16'(old_period), stamp);
                check_event(2, 16'hfea1, stamp);
                corrupt_crc = crc_step(crc_step(8'h00, 8'hff), 8'h55) ^ 8'h01;
                check_event(4, {8'h0, corrupt_crc}, stamp);
                check_event(3, 16'hff02, stamp);
                check_event(1, 16'(new_period), stamp);
                check_event(2, 16'h0192, stamp);
                latency = (integer'(stamp) - offset - changed_cycle) & 16'hffff;
                if (latency < 40*new_period || latency > 46*new_period)
                    $fatal(1, "Unexpected reacquisition latency %0d ticks", latency);
                check_event(7, 16'h0001, stamp);
                check_event(6, 16'h0001, stamp);
                check_empty();
                $display("METRIC adaptive delivered=2 false_delivery=0 gap_start=255 gap_count=2 reacquire_cycles=%0d clock_hz=%0d", latency, CLOCK_HZ);
            end
        end
    endtask

    task automatic rate_range_test;
        reg [15:0] stamp;
        integer rates [4];
        integer start_cycle;
        rates[0] = ticks_us(10);
        rates[1] = ticks_us(5) / 2;
        rates[2] = ticks_us(7);
        rates[3] = ticks_us(3);
        peer_enable[6] = 1;
        peer_out[6] = 1;
        write_reg(CONTROL, 1);
        repeat (30) @(negedge clk);
        for (integer j=0; j<4; j++)
            send_frame(8'(j), 8'(8'h5a ^ j), rates[j], 0, 0, start_cycle);
        repeat (250) @(negedge clk);
        for (integer j=0; j<4; j++) begin
            check_event(1, 16'(rates[j]), stamp);
            check_event(2, {8'(j), 8'(8'h5a ^ j)}, stamp);
        end
        check_empty();
        $display("METRIC four rates passed including 100000 and 400000 baud, zero host accesses during traffic");
    endtask

    function automatic [31:0] next_random(input [31:0] current);
        reg [31:0] state;
        state = current ^ (current << 13);
        state = state ^ (state >> 17);
        next_random = state ^ (state << 5);
    endfunction

    task automatic asymmetry_test;
        localparam [31:0] SEED = 32'h92c04a15;
        reg [31:0] rng;
        integer period, previous_period, rise_ns, phase, training_cycle;
        reg [7:0] payload;
        reg [15:0] stamp;
        rng = SEED;
        previous_period = 0;
        peer_enable[6] = 1;
        peer_out[6] = 1;
        write_reg(CONTROL, 1);
        for (integer j=0; j<24; j++) begin
            if (j < 8) begin
                period = ticks_us(8);
                rise_ns = j[0] ? 33 : 25;
            end else begin
                rng = next_random(rng);
                period = ticks_us(3 + (rng % 8));
                rng = next_random(rng);
                rise_ns = 20 + (rng % 61);
            end
            rng = next_random(rng);
            phase = 1 + (rng % (TICK - 1));
            rng = next_random(rng);
            payload = rng[7:0];
            send_frame(8'(j), payload, period, 0, 0, training_cycle, rise_ns, phase);
            repeat (200) @(negedge clk); // Allow CRC validation after the final stop bit.
            if (period != previous_period)
                check_event(1, 16'(period), stamp);
            check_event(2, {8'(j), payload}, stamp);
            check_empty();
            previous_period = period;
        end
        $display("METRIC asymmetry seed=%08x accepted=24 includes_125k_rise_delay_ns=25,33", SEED);
    endtask

    task automatic restart_test;
        integer period, training_cycle;
        reg [15:0] stamp;
        period = ticks_us(8);
        peer_enable[6] = 1;
        peer_out[6] = 1;
        write_reg(CONTROL, 1);

`ifdef HYBRID_BENCH
        begin
            reg [31:0] selected;
            write_reg(8'h38, 0);
            read_reg(8'h38, selected);
            if (selected !== 1) $fatal(1, "Active firmware lost SRAM");
        end
`endif
        send_frame(8'd100, 8'ha1, period, 0, 0, training_cycle);
        send_frame(8'd0, 8'hb0, period, 0, 0, training_cycle);
        check_event(1, 16'(period), stamp);
        check_event(2, 16'h64a1, stamp);
        check_event(7, 16'h0000, stamp);
        check_empty();

        // A high idle window allows a restarted sender to claim a new anchor.
        #(TICK*ticks_us(955));
        send_frame(8'd0, 8'hb1, period, 0, 0, training_cycle);
        send_frame(8'd0, 8'hb2, period, 0, 0, training_cycle);
        send_frame(8'd1, 8'hc1, period, 0, 0, training_cycle);
        check_event(6, 16'h0001, stamp);
        check_event(9, 16'h00b1, stamp);
        check_event(7, 16'h0000, stamp);
        check_event(2, 16'h01c1, stamp);
        check_empty();

        // A held-low timeout reports loss of signal but preserves the anchor.
        @(negedge clk);
        peer_out[6] = 0;
        #(TICK*ticks_us(955));
        peer_out[6] = 1;
        #(TICK*ticks_us(140));
        send_frame(8'd0, 8'hb3, period, 0, 0, training_cycle);
        check_event(6, 16'h0001, stamp);
        check_event(5, 16'h0001, stamp);
        check_event(7, 16'h0000, stamp);
        check_empty();
        // Exact replay after a long pause is ambiguous. Flag the delivered
        // packet itself. A second copy within the session must be rejected.
        #(TICK*ticks_us(1000));
        send_frame(1, 8'hc1, period, 0, 0, training_cycle);
        send_frame(1, 8'hc1, period, 0, 0, training_cycle);
        check_event(9, 16'h01c1, stamp);
        check_event(7, 1, stamp);
        check_empty();
        // A corrupt packet cannot consume the pending boundary. No inferred
        // loss count across the pause, then resume normal gap accounting.
        #(TICK*ticks_us(2000));
        send_frame(3, 8'hd0, period, 1, 0, training_cycle);
        send_frame(5, 8'hd1, period, 0, 0, training_cycle);
        send_frame(8, 8'hd2, period, 0, 0, training_cycle);
        check_event(6, 1, stamp);
        check_event(4, crc_step(crc_step(0, 3), 8'hd0) ^ 1, stamp);
        check_event(9, 16'h05d1, stamp);
        check_event(3, 16'h0602, stamp);
        check_event(2, 16'h08d2, stamp);
        check_empty();
        $display("METRIC session flagged_resume=3 exact_replay=1 gap_after_resume=2");
        $display("METRIC restart sequence=100,0 accepted_after_idle=4 stale_or_duplicate_rejected=4");
    endtask

    bit watch_open_drain = 0;
    always @(negedge clk)
        if (watch_open_drain && ((out[6] & oe[6]) !== 1'b0))
            $fatal(1, "Target drove the open-drain bus high");

    task automatic pulse_reset;
        time released, began, ended;
        @(negedge clk);
        #2;
        peer_enable[6] = 1;
        #(TICK*ticks_us(500));
        peer_enable[6] = 0;
        released = $time;
        @(negedge pins[6]);
        began = $time;
        @(posedge pins[6]);
        ended = $time;
        if (began - released < TICK*ticks_us(30) ||
            began - released > TICK*(ticks_us(30)+5) ||
            ended - began != TICK*(ticks_us(150)-ticks_us(30)))
            $fatal(1, "Presence pulse outside the programmed window");
        $display("METRIC delay_to_presence_ticks=%0d presence_width_ticks=%0d",
                 (began-released)/TICK,(ended-began)/TICK);
        #(TICK*ticks_us(60));
    endtask

    task automatic write_onewire(input [7:0] data);
        integer low_us;
        for (integer j=0; j<8; j++) begin
            low_us = data[j] ? 6 : 62;
            peer_enable[6] = 1;
            #(TICK*ticks_us(low_us));
            peer_enable[6] = 0;
            #(TICK*ticks_us(75-low_us));
        end
    endtask

    task automatic read_onewire(output [7:0] data);
        for (integer j=0; j<8; j++) begin
            peer_enable[6] = 1;
            #(TICK*ticks_us(6));
            peer_enable[6] = 0;
            #(TICK*ticks_us(7));
            if (pins[6] !== 0 && pins[6] !== 1) $fatal(1, "One-wire bus contention");
            data[j] = pins[6];
            #(TICK*ticks_us(52));
            if (pins[6] !== 1) $fatal(1, "Target failed to release the end of a read slot");
            #(TICK*ticks_us(10));
        end
    endtask

    task automatic sensor_test(input bit inject_crc, input bit overflow);
        reg [7:0] data;
        reg [7:0] crc;
        reg [31:0] word, dropped, status;
        reg [15:0] stamp;
        localparam [63:0] DATA = 64'h50054b467fff0c10;
        watch_open_drain = 1;
        write_reg(CONTROL, 1);
        repeat (30) @(negedge clk);
        if (overflow) begin
            for (integer j=0; j<12; j++) begin
                pulse_reset();
                write_onewire(8'hcc);
                write_onewire(8'h44);
            end
            read_reg(DROPPED, dropped);
            read_reg(STATUS, status);
            if (dropped !== 4 || status[7:4] !== 8 || status[2] !== 0)
                $fatal(1, "Wrong telemetry overflow behavior: count=%d status=%x", dropped, status);
            $display("METRIC 12 timed responses with FIFO full, four telemetry records dropped");
        end else begin
            pulse_reset();
            write_onewire(8'hcc);
            write_onewire(8'h44);
            pulse_reset();
            write_onewire(8'hcc);
            write_onewire(8'hbe);
            crc = 0;
            for (integer j=0; j<8; j++) begin
                read_onewire(data);
                if (data !== DATA[63 - 8*j -: 8])
                    $fatal(1, "Scratchpad byte %0d was %02x", j, data);
                crc = crc_step(crc, data);
            end
            read_onewire(data);
            if (data !== (inject_crc ? 8'h1d : crc) || (data == crc) == inject_crc)
                $fatal(1, "Incorrect sensor CRC scenario: wire %02x calculated %02x", data, crc);
            next_event(word, stamp);
            if (word[19:16] !== 8) $fatal(1, "Presence event missing");
            next_event(word, stamp);
            if (word[19:16] !== 8) $fatal(1, "Second presence event missing");
            check_empty();
            $display("METRIC scratchpad_crc=%02x expected=%02x firmware_injected=%0d", data, crc, inject_crc);
        end
    endtask

    task automatic concurrent_test(input string spi_program);
        reg [31:0] status, rx;
        localparam [31:0] MOSI = 32'h81a63cd2;
        load_program(spi_program, 0);
        for (integer j=3; j>=0; j--) write_reg(8'h04, {24'h0, MOSI[j*8+:8]});
        watch_open_drain = 1;
        write_reg(CONTROL, 1);
        repeat (30) @(negedge clk);
        fork
            pulse_reset();
            begin
                @(negedge pins[6]); // Reset.
                @(posedge pins[6]);
                @(negedge pins[6]); // Presence, concurrently with this SPI burst.
                write_reg(8'h00, 1);
            end
            begin
                @(negedge pins[3]);
                for (integer j=31; j>=0; j--) begin
                    @(posedge pins[0]);
                    if (pins[3] !== 0 || pins[6] !== 0 || pins[1] !== MOSI[j] || oe[2] !== 0)
                        $fatal(1, "Concurrent SPI bit %0d failed", j);
                end
                @(posedge pins[3]);
                if (pins[6] !== 0) $fatal(1, "SPI outlasted presence pulse");
            end
        join
        for (integer j=0; j<4; j++) begin
            read_reg(8'h05, rx);
            if (rx[7:0] !== 8'hff) $fatal(1, "Concurrent SPI receive %0d was %x", j, rx);
        end
        read_reg(8'h01, status);
        if (status[0] !== 0 || status[3] !== 0) $fatal(1, "Concurrent shifter status %x", status);
        write_onewire(8'hcc);
        write_onewire(8'h44);
        $display("METRIC all 32 SPI clocks during an unchanged 1-Wire presence pulse");
    endtask

`ifdef AUTONOMOUS_LINK
    `include "lead/link/link_tests.svh"
    `include "lead/link/link_edges.svh"
`endif
    string scenario, program_path, spi_path;
`ifdef BLIND_REPLIES
    `include "evaluation/holdout/peer.svh"
`elsif BREADTH
    `include "evaluation/breadth/peer.svh"
`elsif RESIDENT_DUAL_RATE
    `include "lead/dual_rate.svh"
`else
    reg [31:0] stop_status;
    initial begin
        if (!$value$plusargs("scenario=%s", scenario) || !$value$plusargs("program=%s", program_path))
            $fatal(1, "Set scenario and program");
        repeat (6) @(negedge clk);
        rst_n = 1;
        repeat (6) @(negedge clk);
`ifdef AUTONOMOUS_LINK
        write_reg(8'h38, 2);
        read_reg(8'h38, stop_status);
        if (stop_status !== 2) $fatal(1, "Link mode not selected");
        begin
            integer fd;
            reg [7:0] address;
            reg [31:0] value;
            fd = $fopen(program_path, "r");
            if (!fd) $fatal(1, "Missing receiver configuration");
            while ($fscanf(fd, "%h %h", address, value) == 2)
                write_reg(address, value);
            $fclose(fd);
        end
`else
`ifdef HYBRID_BENCH
        raw_read_reg(8'h38, stop_status);
        if (stop_status !== 0) $fatal(1, "Reset did not select Resident");
        raw_write_reg(8'h38, 2);
        raw_read_reg(8'h38, stop_status);
        if (stop_status !== 0) $fatal(1, "Accepted invalid mode");
        raw_write_reg(8'h00, 1);
        raw_write_reg(8'h38, 1);
        raw_read_reg(8'h38, stop_status);
        if (stop_status !== 0) $fatal(1, "Active lane lost SRAM");
        raw_write_reg(8'h00, 2);
`endif
        write_reg(8'h20, 32'h40);
        read_reg(8'h20, stop_status);
        if (stop_status !== 32'h40) $fatal(1, "Reactive ownership not configured");
        load_program(program_path, 8'h40);
`endif
        if (scenario == "adaptive" || scenario == "fixed" || scenario == "training")
            adaptive_test(scenario == "fixed", scenario == "training");
`ifdef AUTONOMOUS_LINK
        else if (scenario == "stress") link_stress();
        else if (scenario == "recovery") link_recovery();
        else if (scenario == "overlap") link_overlap();
        else if (scenario == "reset") link_reset();
        else if (scenario == "silence_edge") link_silence_edge();
        else if (scenario == "stop_edge") link_stop_edge();
`endif
        else if (scenario == "range")
            rate_range_test();
        else if (scenario == "asymmetry")
            asymmetry_test();
        else if (scenario == "restart")
            restart_test();
        else if (scenario == "sensor" || scenario == "sensor_bad" || scenario == "overflow")
            sensor_test(scenario == "sensor_bad", scenario == "overflow");
        else if (scenario == "concurrent") begin
            if (!$value$plusargs("spi=%s", spi_path)) $fatal(1, "Set +spi");
            concurrent_test(spi_path);
        end
        else $fatal(1, "Unknown scenario: %s", scenario);
        write_reg(CONTROL, 2);
        read_reg(STATUS, stop_status);
        if (stop_status[0] !== 0 || oe[6] !== 0) $fatal(1, "STOP did not release the bus");
`ifdef HYBRID_BENCH
        // SPI HALT retains driven levels. Explicitly STOP both engines
        // before returning GPIO and SRAM ownership to Resident.
        if (scenario == "concurrent") begin
            if (oe === 0) $fatal(1, "Expected SPI idle levels after HALT");
            raw_write_reg(8'h38, 0);
            raw_read_reg(8'h38, stop_status);
            if (stop_status !== 1) $fatal(1, "Switched while SPI pins still driven");
        end
        raw_write_reg(8'h00, 2);
        raw_write_reg(8'h38, 0);
        raw_read_reg(8'h38, stop_status);
        if (stop_status !== 0 || oe !== 0) $fatal(1, "Handoff to Resident failed");
`endif
        $display("PASS %s @ %0d Hz", scenario, CLOCK_HZ);
        $finish;
    end

`endif
    initial begin
`ifdef BREADTH
        #120_000_000;
`else
        #20_000_000;
`endif
        $fatal(1, "Test timeout: %s", scenario);
    end
endmodule

`default_nettype wire
