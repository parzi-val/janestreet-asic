`timescale 1ps/1ps
`default_nettype none
`ifndef RESIDENT_TOP
`define RESIDENT_TOP tt_um_js_protocol_emulator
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
    bit model_board_host;
    reg rp_clk = 0;
    reg [3:0] spi_meta, spi_sync;
    bit byte_irq, irq_taken;
    integer board_stall = 0, rp_phase = 0;
    reg [4:0] board_meta, board_reply;
    wire [7:0] board_ui;
    wire [4:0] board_uo;
    initial begin
        wait (model_board_host);
        if ($value$plusargs("rp_phase=%d", rp_phase)) #(rp_phase);
        forever #4167 rp_clk = !rp_clk;
    end
    assign #(pad_ps) board_ui = ui;
    assign #(pad_ps) board_uo = uo[4:0];
    always @(posedge rp_clk) begin
        spi_meta <= gpio[3:0];
        spi_sync <= spi_meta;
        board_meta <= board_uo;
        board_reply <= board_meta;
    end
    bit check_receive_pin, use_onewire_bus, use_i2c_bus, i2c_ack_high;
    bit uart_tx_active, mirror_spi;
    // A second target can listen to the same command and drive a separate reply.
    wire [3:0] upper_inputs = mirror_spi ? {gpio[3], gpio[2], 1'b0, gpio[0]} : gpio[7:4];
    tri1 dq, sda;
    assign dq = gpio[0] ? 1'bz : 1'b0;
    assign dq = enable_pads[0] ? output_pads[0] : 1'bz;
    assign sda = gpio[1] ? 1'bz : 1'b0;
    assign sda = enable_pads[1] ? output_pads[1] : 1'bz;
    assign #(pad_ps) input_pads = {upper_inputs, gpio[3:2], use_i2c_bus ? sda : gpio[1],
                                   use_onewire_bus ? dq : gpio[0]};
    assign #(pad_ps) output_pads = out;
    assign #(pad_ps) enable_pads = oe;
    always @(oe[0])
        if (check_receive_pin && oe[0] !== 0)
            $fatal(1, "DUT drives GPIO0 while receiving");
    always @(enable_pads[0] or output_pads[0])
        if (use_onewire_bus && enable_pads[0] && output_pads[0] !== 0)
            $fatal(1, "1-Wire drives DQ high");
    always @(enable_pads[1] or output_pads[1])
        if (use_i2c_bus && enable_pads[1] && output_pads[1] !== 0)
            $fatal(1, "I2C drives SDA high");
    always @(sda)
        if (i2c_ack_high && sda !== 0)
            $fatal(1, "I2C target released ACK while SCL was high");

    `RESIDENT_TOP dut (
        .clk(clk), .rst_n(rst_n), .ena(1'b1), .ui_in(model_board_host ? board_ui : ui), .uo_out(uo),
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

    task automatic read_reg(input [7:0] address, output [31:0] value);
        reg [3:0] ignored, nibble;
        beat(1, 0, ignored);
        beat(0, address[3:0], ignored);
        beat(0, address[7:4], ignored);
        for (integer i = 0; i < 8; i++) begin
            beat(0, 0, nibble);
            value[4*i+:4] = nibble;
        end
    endtask

    task automatic expect_reg(input [7:0] address, input [31:0] expected);
        reg [31:0] value;
        read_reg(address, value);
        if (value !== expected)
            $fatal(1, "Register %h returned %h, expected %h", address, value, expected);
    endtask

    task automatic byte_access(input bit writing, input [7:0] address, input [7:0] value,
                               output [7:0] received);
        reg [3:0] ignored, low, high;
        beat(1, writing ? 4'h3 : 4'h2, ignored);
        beat(0, address[3:0], ignored);
        beat(0, address[7:4], ignored);
        beat(0, value[3:0], low);
        beat(0, value[7:4], high);
        received = {high, low};
    endtask

    task automatic byte_transfer(input bit writing, input [7:0] address, input [7:0] value);
        reg [7:0] received;
        byte_access(writing, address, value, received);
        if (!writing && received !== value)
            $fatal(1, "Byte read of %h returned %h, expected %h", address, received, value);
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
    time last_miso_change, min_setup = 64'hffffffffffffffff;
    always @(output_pads[1] or enable_pads[1])
        last_miso_change = $time;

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

    bit spi_lsb = 0;
    function automatic integer wire_bit(input integer index);
        wire_bit = spi_lsb ? index ^ 7 : index;
    endfunction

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
            if ($test$plusargs("compact_load") && value < 256)
                byte_transfer(1, address, value[7:0]);
            else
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

    // Independent serial CRC reference. The DUT indexes a byte table instead.
    function automatic [7:0] update_crc(input [7:0] previous, data);
        reg [7:0] crc;
        crc = previous;
        for (integer i = 7; i >= 0; i--)
            crc = {crc[6:0], 1'b0} ^ ((crc[7] ^ data[i]) ? 8'h07 : 8'h00);
        update_crc = crc;
    endfunction

    function automatic [7:0] command_byte(input integer index);
        // Follow the 123456789 check vector with all 256 command values.
        command_byte = index < 9 ? 8'h31 + index : index - 9;
    endfunction

    task automatic lookup_frame(input integer mode, half_ps, phase, bits);
        reg [7:0] data, following, expected, crc;
        reg next_mosi;
        expected = 8'h96;
        crc = 0;
        @(posedge clk);
        #(phase);
        gpio[2] = 0;
        gpio[3] = 0;
        #(6*TICK);
        for (integer n = 0; n < bits; n++) begin
            integer i;
            i = 7 - (n % 8);
            data = command_byte(n / 8);
            following = command_byte(n / 8 + 1);
            next_mosi = i == 0 ? following[7] : data[i-1];
            // In the single-target case every seventh capture collides with
            // an ordinary SRAM miss. Each lane must get its own response.
            if (i == 1 && !mirror_spi && !mode[0]) gpio[4] = !gpio[4];
            if (mode[0]) begin
                gpio[2] = data[i];
                gpio[0] = !mode[1];
                #(half_ps);
                if (i == 1 && !mirror_spi) gpio[4] = !gpio[4];
            end
            sample_miso(n, mode, phase, expected[i]);
            if (mirror_spi && (enable_pads[5] !== 1 || output_pads[5] !== crc[i]))
                $fatal(1, "CRC mismatch mode=%0d bit=%0d expected=%b got=%b",
                       mode, n, crc[i], output_pads[5]);
            gpio[0] = mode[0] ? mode[1] : !mode[1];
            #(half_ps);
            if (!mode[0]) begin
                gpio[0] = mode[1];
                gpio[2] = next_mosi;
                #(half_ps);
            end
            if (i == 0) begin
                if (!mirror_spi && (enable_pads[5] !== 1 || output_pads[5] !== gpio[4]))
                    $fatal(1, "Lost competing lane action at bit %0d", n);
                expected = (data * 73 + 19) ^ 8'ha5;
                crc = update_crc(crc, data);
                if (n == 71 && crc !== 8'hf4) $fatal(1, "CRC check vector mismatch");
            end
        end
        deselect_spi();
        if (mirror_spi && enable_pads[5] !== 0)
            $fatal(1, "CRC lane drove output after deselection");
    endtask

    task automatic lookahead_test(input integer mode, half_ps);
        integer edges, requests, count;
        mirror_spi = $test$plusargs("dual_lookup");
        gpio[0] = mode[1];
        gpio[3] = 1;
        load_spi_rules();
        if (!mirror_spi) begin
            write_reg(8'h12, 32'h0c);
            write_reg(8'h20, 32'ha0);
            write_reg(8'h21, 32'h60); // GPIO4 rising drives GPIO5 high.
            write_reg(8'h20, 32'hc0);
            write_reg(8'h21, 32'h40);
        end
        write_reg(8'h10, 1);
        write_reg(8'h00, 1);
        edges = 0;
        requests = 0;
        for (integer phase = 0; phase < 16; phase++) begin
            // Abort immediately after a prefetched prefix. Next CS must restart.
            lookup_frame(mode, half_ps, 50 + phase*TICK/16, 7);
            count = phase == 0 ? 266 : 11;
            lookup_frame(mode, half_ps, 50 + phase*TICK/16, count*8);
            edges = edges + 14 + count*16;
            requests = requests + count + 1;
        end
        expect_reg(8'h04, edges);
        expect_reg(8'h14, mirror_spi ? edges : requests);
        expect_reg(8'h06, 0);
        expect_reg(8'h16, 0);
        write_reg(8'h00, 2);
        write_reg(8'h10, 2);
        $display("LOOKAHEAD PASS mode=%0d dual=%0d phases=16 stream=266 edges=%0d requests=%0d min_setup_ps=%0d",
                 mode, mirror_spi, edges, requests, min_setup);
    endtask

    function automatic [7:0] stream_tx(input integer byte_index);
        stream_tx = 8'h3b ^ (byte_index * 37);
    endfunction

    function automatic [7:0] stream_rx(input integer byte_index);
        stream_rx = 8'hc7 ^ (byte_index * 73);
    endfunction

    // The real watcher stalls at IRQ BLOCK until the link acknowledges it.
    // Count synchronized pin edges, including the time spent off the bus.
    task automatic watch_spi(input integer count);
        do @(posedge rp_clk); while (spi_sync[3] !== 0);
        repeat (count) begin
            @(posedge rp_clk); // SET X, 7
            repeat (8) begin
                do @(posedge rp_clk); while (spi_sync[0] !== 1);
                do @(posedge rp_clk); while (spi_sync[0] !== 0);
                @(posedge rp_clk); // JMP X--
            end
            @(posedge rp_clk);
            byte_irq <= 1;
            do @(posedge rp_clk); while (!irq_taken);
            byte_irq <= 0;
            @(posedge rp_clk); // JMP Y--
        end
    endtask

    task automatic send_spi_byte;
        gpio[3] = 0;
        for (integer i = 31; i >= 24; i--) begin
            gpio[2] = SPI_MOSI[i];
            #(8*TICK);
            gpio[0] = 1;
            #(8*TICK);
            gpio[0] = 0;
        end
        #(8*TICK);
        gpio[3] = 1;
    endtask

    task automatic exchange_guards;
        reg [3:0] reply;
        gpio[3] = 1;
        load_spi_rules();
        for (integer lane = 0; lane < 2; lane++) begin
            if (lane == 1) begin
                write_reg(8'h12, 8);
                write_reg(8'h15, 32'h135);
                write_reg(8'h18, 32'hc0107fa0);
                write_reg(8'h19, 32'hc0207fc0);
            end
            beat(1, 4 + lane, reply);
            beat(0, 0, reply);
            if (reply !== 0) $fatal(1, "Exchange accepted empty RX");
            beat(0, 1, reply);
            beat(0, 2, reply);
            expect_reg(16*lane + 6, 0);
            write_reg(16*lane + 6, 8'h64);
            write_reg(16*lane, 1);
            @(posedge clk);
            send_spi_byte();
            expect_reg(16*lane + 6, 8);
            beat(1, 4 + lane, reply);
            beat(0, 0, reply);
            if (reply !== 1) $fatal(1, "Exchange rejected ready queue");
            beat(0, 3, reply);
            if (reply !== 6) $fatal(1, "Wrong first nibble");
            expect_reg(16*lane + 6, 8); // Abandon the half-sent byte.
            for (integer j = 0; j < 4; j++) write_reg(16*lane + 6, j);
            beat(1, 4 + lane, reply);
            beat(0, 0, reply);
            if (reply !== 0) $fatal(1, "Exchange accepted full TX");
            beat(0, 3, reply);
            beat(0, 4, reply);
            expect_reg(16*lane + 6, 12);
            expect_reg(16*lane + 7, 8'h96);
            write_reg(16*lane, 2);
            write_reg(16*lane + 6, 8'h64);
            write_reg(16*lane, 1);
            // The second lane drives pin 5, so check the FIFO outcome on both.
            send_spi_byte();
            beat(1, 4 + lane, reply);
            beat(0, 0, reply);
            if (reply !== 1) $fatal(1, "Exchange readiness missing");
            beat(0, 3, reply);
            if (reply !== 6) $fatal(1, "Wrong low nibble");
            beat(0, 4, reply);
            if (reply !== 9) $fatal(1, "Wrong high nibble");
            expect_reg(16*lane + 6, 1);
            write_reg(16*lane, 2);
        end
        $display("EXCHANGE GUARDS PASS both lanes, empty RX, interrupted frame, full TX");
    endtask

    // Emulate the PIO instruction cadence at 120 MHz with a ready DMA FIFO,
    // a two-flop input synchronizer, and the extra pad delay in both directions.
    // The upper four bits of each row contain a reply nibble to check if bit 13 is set.
    task automatic board_stream_exchange(input reg [17:0] word);
        repeat (board_stall + 2) @(posedge rp_clk); // DMA delay, OUT gate, JMP.
        if (word[0]) begin
            do @(posedge rp_clk); while (!byte_irq);
            irq_taken <= 1;
        end
        @(posedge rp_clk);
        irq_taken <= 0;
        if (word[5] !== ui[4] || word[11] !== ~ui[4])
            $fatal(1, "Incorrect initial request toggle in the board batch");
        ui <= {2'b00, word[6:1]};
        repeat (4) @(posedge rp_clk);
        ui <= {2'b00, word[12:7]};
        do @(posedge rp_clk); while (board_reply[4] !== word[11]);
        repeat (2) @(posedge rp_clk); // WAIT delay and IN.
        if (word[13] && board_reply[3:0] !== word[17:14])
            $fatal(1, "Board host reply %h, expected %h", board_reply[3:0], word[17:14]);
    endtask

    task automatic spi_continuous(input integer mode, input integer half_ps, input bit short_host,
                                  input integer phase_ps);
        localparam [7:0] TX = FIRMWARE_TARGET ? 8'h04 : 8'h06;
        localparam [7:0] RX = FIRMWARE_TARGET ? 8'h05 : 8'h07;
        localparam integer BYTES = 32;
        integer clocked_bytes, step, pair_beats;
        bit table_stream, measure_spi;
        time byte_time [0:31];
        time longest_pair;
        reg [17:0] board_words [0:299]; // 32 five-beat reads and 28 five-beat writes.
        string board_path;
        reg [7:0] tx_byte, rx_byte, next_rx_byte;
        time service_start, longest_service;
        table_stream = $test$plusargs("table_stream");
        measure_spi = $test$plusargs("measure_spi");
        if (short_host && FIRMWARE_TARGET)
            $fatal(1, "Firmware target expects full-width host frames");
        clocked_bytes = 0;
        longest_service = 0;
        longest_pair = 0;
        pair_beats = $test$plusargs("exchange") ? 4 : 10;
        if ($value$plusargs("board_host=%s", board_path)) begin
            model_board_host = 1;
            if (mode != 0) $fatal(1, "Board watcher requires SPI mode 0");
            if ($value$plusargs("board_stall=%d", board_stall) && board_stall < 0)
                $fatal(1, "Negative DMA delay");
            $readmemh(board_path, board_words, 0, 28 * pair_beats + 19);
        end
        gpio[0] = mode[1];
        gpio[3] = 1;
        load_spi_rules();
        if (table_stream && (mode != 0 || model_board_host || short_host))
            $fatal(1, "Table stream requires mode 0 with no host");
        if (short_host && !model_board_host) begin
            abort_byte_write();
            byte_transfer(1, 8'h13, 8'hc9);
            expect_reg(8'h13, 32'h000000c9);
            byte_transfer(0, 8'h13, 8'hc9);
        end
        for (integer index = 0; !table_stream && index < 4; index++) begin
            if (model_board_host)
                byte_transfer(1, 8'h06, stream_tx(index));
            else
                write_reg(TX, {24'b0, stream_tx(index)});
        end
        write_reg(8'h00, 1);
        if (FIRMWARE_TARGET) repeat (12) @(negedge clk);
        fork
            begin
                if (model_board_host) watch_spi(BYTES);
            end
            begin
                @(posedge clk);
                #(phase_ps);
                if (measure_spi) measure = 1;
                rx_byte = stream_rx(0);
                gpio[2] = rx_byte[wire_bit(7)];
                gpio[3] = 0;
                #(SPI_SELECT_CLOCKS*TICK);
                for (integer index = 0; index < BYTES; index++) begin
                    tx_byte = stream_tx(index);
                    rx_byte = stream_rx(index);
                    next_rx_byte = stream_rx(index + 1);
                    for (integer i = 7; i >= 0; i--)
                        transfer_spi_bit(mode, phase_ps, half_ps, index*8 + i, rx_byte[wire_bit(i)],
                                         i > 0 ? rx_byte[wire_bit(i-1)] : next_rx_byte[wire_bit(7)], tx_byte[wire_bit(i)], 0);
                    byte_time[index] = $time - half_ps; // Last falling SCK edge.
                    clocked_bytes++;
                end
                deselect_spi();
                if (measure_spi) begin
                    // Equal windows. Include the final RX pop and exclude status reads.
                    #2000000;
                    if (model_board_host && step != 28 * pair_beats + 20)
                        $fatal(1, "Host missed measurement deadline");
                    measure = 0;
                end
            end
            begin
                step = 0;
                for (integer index = 0; !table_stream && index < BYTES; index++) begin
                    if (!model_board_host) wait (clocked_bytes > index);
                    service_start = $time;
                    if (model_board_host) begin
                        for (integer n = 0; n < (index + 4 < BYTES ? pair_beats : 5); n++) begin
                            if (board_words[step][0] !== (n == 0))
                                $fatal(1, "Incorrect board SPI pacing flag on beat %0d", step);
                            board_stream_exchange(board_words[step]);
                            step++;
                        end
                        service_start = byte_time[index];
                        if (index + 4 < BYTES && $time - service_start > longest_pair)
                            longest_pair = $time - service_start;
                    end else if (short_host) begin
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
            expect_reg(8'h01, 3);
        end else begin
            expect_reg(8'h06, 0);
            expect_reg(8'h04, 16*BYTES);
        end
        write_reg(8'h00, 2);
        if (model_board_host)
            $display("BOARD pair_beats=%0d max_pair_ps=%0d beats=%0d", pair_beats, longest_pair, step);
        $display("SPI STREAM PASS mode=%0d half_ps=%0d pad_ps=%0d bytes=%0d host_service_ps=%0d short=%0d",
                 mode, half_ps, pad_ps, BYTES, longest_service, short_host);
    endtask

    // -------------------------------------------------------------------------
    // UART receive: 8N1, with all eight data-bit timeouts resident.
    // -------------------------------------------------------------------------
    integer uart_bit_clocks = 521;
    localparam logic [31:0] UART_TX_PRELOAD = 32'hffa50042;

    task automatic uart_timing;
        if ($value$plusargs("uart_bit_clocks=%d", uart_bit_clocks) && uart_bit_clocks < 1)
            $fatal(1, "UART bit period must be positive");
    endtask

    task automatic load_uart_rules;
        string program_path;
        integer file_id, scanned;
        reg [7:0] address;
        reg [31:0] value;
        if (!$value$plusargs("uart_program=%s", program_path))
            $fatal(1, "Set +uart_program for UART test");
        file_id = $fopen(program_path, "r");
        if (!file_id) $fatal(1, "Cannot open %s", program_path);
        scanned = $fscanf(file_id, "%h %h", address, value);
        while (scanned == 2) begin
            write_reg(address, value);
            scanned = $fscanf(file_id, "%h %h", address, value);
        end
        if (!$feof(file_id)) $fatal(1, "Invalid program file %s", program_path);
        $fclose(file_id);
    endtask

    task automatic send_uart_byte(input [7:0] data, input bit good_stop);
        gpio[0] = 0;
        #(uart_bit_clocks * TICK);
        for (integer i = 0; i < 8; i++) begin
            gpio[0] = data[i];
            #(uart_bit_clocks * TICK);
        end
        gpio[0] = good_stop;
        #(uart_bit_clocks * TICK);
    endtask

    task automatic uart_receive;
        integer uart_byte_arg;
        reg [7:0] test_byte;
        uart_timing();
        gpio[0] = 1;
        gpio[7] = 1;    // always-active qualify pin for rule_serial
        load_uart_rules();
        check_receive_pin = 1;
        if (oe[0] !== 0) $fatal(1, "UART drives GPIO0 before START");
        write_reg(8'h00, 1);
        repeat (4) @(negedge clk);
        test_byte = $value$plusargs("uart_byte=%h", uart_byte_arg) ? uart_byte_arg[7:0] : 8'hA5;
        send_uart_byte(test_byte, 0);
        expect_reg(8'h06, 0);  // Bad stop: no payload or TX underrun.
        gpio[0] = 1;
        #(uart_bit_clocks * TICK);
        send_uart_byte(test_byte, 1);
        send_uart_byte(~test_byte, 1);
        expect_reg(8'h06, 32'h10);  // Two back-to-back frames queued.
        expect_reg(8'h07, {24'b0, test_byte});
        expect_reg(8'h07, {24'b0, ~test_byte});
        expect_reg(8'h06, 0);
        write_reg(8'h00, 2);
        $display("UART PASS byte=%02h clocks_per_bit=%0d bad stop rejected", test_byte, uart_bit_clocks);
    endtask

    task automatic uart_start_glitches;
        int unsigned seed = 32'h806edaf7;
        int unsigned width_clocks, gap_clocks, phase_ps;
        integer trials;
        reg [7:0] expected;
        uart_timing();
        trials = uart_bit_clocks > 1000 ? 6 : 24;
        gpio[0] = 1;
        gpio[7] = 1;
        load_uart_rules();
        check_receive_pin = 1;
        write_reg(8'h00, 1);
        repeat (4) @(negedge clk);

        // An isolated short low must not queue 0xff.
        gpio[0] = 0;
        #(6 * TICK);
        gpio[0] = 1;
        #(11 * uart_bit_clocks * TICK);
        expect_reg(8'h06, 0);

        // A real frame soon after a glitch must retain its byte boundary.
        gpio[0] = 0;
        #(6 * TICK);
        gpio[0] = 1;
        #(1200 * TICK);
        send_uart_byte(8'h42, 1);
        expect_reg(8'h06, 32'h08);
        expect_reg(8'h07, 32'h42);

        // Sweep deterministic random sub-clock phases, pulse widths, delays
        // before the next valid start, and receive data.
        for (integer trial = 0; trial < trials; trial++) begin
            phase_ps = $urandom(seed) % TICK;
            width_clocks = 6 + $urandom(seed) % (uart_bit_clocks / 3);
            gap_clocks = uart_bit_clocks + $urandom(seed) % (3 * uart_bit_clocks);
            expected = $urandom(seed);
            #(phase_ps + 1);
            gpio[0] = 0;
            #(width_clocks * TICK);
            gpio[0] = 1;
            #(gap_clocks * TICK);
            send_uart_byte(expected, 1);
            expect_reg(8'h06, 32'h08);
            expect_reg(8'h07, {24'b0, expected});
        end
        expect_reg(8'h06, 0);
        write_reg(8'h00, 2);
        $display("UART START PASS clocks_per_bit=%0d rejected_glitches=%0d recovered_bytes=%0d",
                 uart_bit_clocks, trials + 2, trials + 1);
    endtask

    task automatic expect_uart_tx_byte(input [7:0] expected);
        reg [7:0] actual;
        @(negedge out[4]);
        uart_tx_active = 1;
        #(uart_bit_clocks * TICK / 2);
        if (oe[4] !== 1 || out[4] !== 0)
            $fatal(1, "UART TX did not hold the start bit low");
        for (integer bit_index = 0; bit_index < 8; bit_index++) begin
            #(uart_bit_clocks * TICK);
            if (oe[4] !== 1) $fatal(1, "UART TX released the pin mid-frame");
            actual[bit_index] = out[4];
        end
        #(uart_bit_clocks * TICK);
        if (oe[4] !== 1 || out[4] !== 1 || actual !== expected)
            $fatal(1, "UART TX byte or stop mismatch: got %02h expected %02h", actual, expected);
        uart_tx_active = 0;
    endtask

    task automatic uart_transmit;
        uart_timing();
        gpio[7] = 1;
        load_uart_rules();
        expect_reg(8'h16, 4);
        write_reg(8'h10, 1);
        wait (oe[4] === 1 && out[4] === 1);
        for (integer index = 0; index < 4; index++)
            expect_uart_tx_byte(UART_TX_PRELOAD[index*8+:8]);
        expect_reg(8'h16, 0);
        #(2 * uart_bit_clocks * TICK);
        if (oe[4] !== 1 || out[4] !== 1)
            $fatal(1, "UART TX pin did not remain high when idle");
        write_reg(8'h16, 8'h96);
        expect_uart_tx_byte(8'h96);
        expect_reg(8'h16, 0);
        write_reg(8'h10, 2);
        if (oe[4] !== 0) $fatal(1, "UART TX pin did not release after STOP");
        $display("UART TX PASS 5 bytes clocks_per_bit=%0d", uart_bit_clocks);
    endtask

    task automatic uart_echo;
        localparam logic [39:0] PAYLOAD = 40'h3cff00a555;
        reg [31:0] rx_status, tx_status, data;
        reg [7:0] byte_data, ignored;
        bit peer_sending;
        bit short_host;

        short_host = $test$plusargs("short_host");
        uart_timing();
        gpio[0] = 1;
        gpio[7] = 1;
        load_uart_rules();
        check_receive_pin = 1;
        if (oe[0] !== 0) $fatal(1, "UART echo drives its RX pin before START");
        write_reg(8'h00, 1);
        write_reg(8'h10, 1);
        wait (oe[4] === 1 && out[4] === 1);
        fork
            begin
                peer_sending = 1;
                for (integer index = 0; index < 5; index++)
                    send_uart_byte(PAYLOAD[index*8+:8], 1);
                peer_sending = 0;
            end
            begin
                for (integer index = 0; index < 5; index++) begin
                    do begin
                        // Match service_echo's register sequence on the board host.
                        read_reg(8'h06, rx_status);
                        read_reg(8'h16, tx_status);
                        if ((rx_status[8:6] | tx_status[8:6]) !== 0)
                            $fatal(1, "UART echo FIFO fault");
                    end while (rx_status[5:3] == 0 || tx_status[2:0] == 4);
                    if (short_host) begin
                        byte_access(0, 8'h07, 0, byte_data);
                        byte_access(1, 8'h16, byte_data, ignored);
                    end else begin
                        read_reg(8'h07, data);
                        write_reg(8'h16, {24'b0, data[7:0]});
                    end
                end
            end
            begin
                for (integer index = 0; index < 5; index++) begin
                    expect_uart_tx_byte(PAYLOAD[index*8+:8]);
                    if (index == 0 && !peer_sending)
                        $fatal(1, "UART echo did not transmit while the peer was sending");
                end
            end
        join
        expect_reg(8'h06, 0);
        expect_reg(8'h16, 0);
        write_reg(8'h00, 2);
        write_reg(8'h10, 2);
        $display("UART ECHO PASS 5 bytes with overlapping RX and TX clocks_per_bit=%0d short=%0d",
                 uart_bit_clocks, short_host);
    endtask

    // -------------------------------------------------------------------------
    // 1-Wire: reset + presence pulse timing, prescaler=255 (4.267 µs/tick)
    // -------------------------------------------------------------------------
    localparam integer OW_DELAY_MIN_NS  = 15_000;
    localparam integer OW_DELAY_MAX_NS  = 60_000;
    localparam integer OW_PULSE_MIN_NS  = 60_000;
    localparam integer OW_PULSE_MAX_NS  = 240_000;

    task automatic load_onewire_rules;
        string program_path;
        integer file_id, scanned;
        reg [7:0] address;
        reg [31:0] value;
        if (!$value$plusargs("onewire_program=%s", program_path))
            $fatal(1, "Set +onewire_program for 1-Wire test");
        file_id = $fopen(program_path, "r");
        if (!file_id) $fatal(1, "Cannot open %s", program_path);
        scanned = $fscanf(file_id, "%h %h", address, value);
        while (scanned == 2) begin
            write_reg(address, value);
            scanned = $fscanf(file_id, "%h %h", address, value);
        end
        if (!$feof(file_id)) $fatal(1, "Invalid program file %s", program_path);
        $fclose(file_id);
    endtask

    task automatic onewire_presence;
        time t_release, t_drive, t_release2;
        time delay_ns, pulse_ns, min_delay, max_delay;
        use_onewire_bus = 1;
        gpio[0] = 1;
        write_reg(8'h0f, rule(3, 1, 0, 1));  // A stale rule could intercept reset qualification.
        load_onewire_rules();
        write_reg(8'h00, 1);
        repeat (4) @(negedge clk);

        min_delay = OW_DELAY_MAX_NS;
        max_delay = 0;
        for (integer trial = 0; trial < 4; trial++) begin
            repeat (34 + 61*trial) @(negedge clk);
            gpio[0] = 0;
            #(trial[0] ? 36000*TICK : 480_000_000);
            gpio[0] = 1;
            t_release = $time;
            #1;
            if (dq !== 1) $fatal(1, "1-Wire master release did not raise DQ");

            wait (dq === 0);
            t_drive = $time;
            wait (dq === 1);
            t_release2 = $time;

            delay_ns = (t_drive - t_release) / 1000;
            pulse_ns  = (t_release2 - t_drive) / 1000;
            if (delay_ns < OW_DELAY_MIN_NS || delay_ns > OW_DELAY_MAX_NS)
                $fatal(1, "1-Wire presence delay %0d ns outside 15–60 µs", delay_ns);
            if (pulse_ns < OW_PULSE_MIN_NS || pulse_ns > OW_PULSE_MAX_NS)
                $fatal(1, "1-Wire presence pulse %0d ns outside 60–240 µs", pulse_ns);
            if (delay_ns < min_delay) min_delay = delay_ns;
            if (delay_ns > max_delay) max_delay = delay_ns;
            repeat (4) @(negedge clk);
            expect_reg(8'h01, 1);  // Running, idle, bus released.
        end
        write_reg(8'h00, 2);
        $display("ONEWIRE PASS 4 resets delay=%0d..%0d ns pulse=%0d ns", min_delay, max_delay, pulse_ns);
    endtask

    // -------------------------------------------------------------------------
    // I²C target: address match, open-drain response and repeated START
    // Lane 0: input=SCL (GPIO0), output=SDA (GPIO1)
    // -------------------------------------------------------------------------
    integer i2c_high_clocks = 300, i2c_low_clocks = 300;

    task automatic i2c_timing;
        if ($value$plusargs("i2c_high_clocks=%d", i2c_high_clocks) && i2c_high_clocks < 1)
            $fatal(1, "I2C high period must be positive");
        if ($value$plusargs("i2c_low_clocks=%d", i2c_low_clocks) && i2c_low_clocks < 1)
            $fatal(1, "I2C low period must be positive");
    endtask

    task automatic load_i2c_rules;
        string program_path;
        integer file_id, scanned;
        reg [7:0] address;
        reg [31:0] value;
        if (!$value$plusargs("i2c_program=%s", program_path))
            $fatal(1, "Set +i2c_program for I2C test");
        file_id = $fopen(program_path, "r");
        if (!file_id) $fatal(1, "Cannot open %s", program_path);
        scanned = $fscanf(file_id, "%h %h", address, value);
        while (scanned == 2) begin
            write_reg(address, value);
            scanned = $fscanf(file_id, "%h %h", address, value);
        end
        if (!$feof(file_id)) $fatal(1, "Invalid program file %s", program_path);
        $fclose(file_id);
    endtask

    task automatic i2c_start;
        gpio[1] = 1;
        #(i2c_low_clocks * TICK);
        gpio[0] = 1;
        #(i2c_high_clocks * TICK);
        gpio[1] = 0;
        #(i2c_high_clocks * TICK);
        gpio[0] = 0;
    endtask

    task automatic i2c_stop;
        gpio[1] = 0;
        #(i2c_low_clocks * TICK);
        gpio[0] = 1;
        #(i2c_high_clocks * TICK);
        gpio[1] = 1;
        #(i2c_high_clocks * TICK);
    endtask

    task automatic i2c_address(input [7:0] address_byte, input bit ack);
        for (integer b = 7; b >= 0; b--) begin
            gpio[1] = address_byte[b];
            #(i2c_low_clocks * TICK);
            gpio[0] = 1;
            #(i2c_high_clocks * TICK);
            gpio[0] = 0;
        end

        gpio[1] = 1;
        #(i2c_low_clocks * TICK);
        if (sda !== !ack || oe[1] !== ack)
            $fatal(1, "I2C ACK before SCL rose for %02h: expected %b, got SDA=%b OE=%b",
                   address_byte, ack, sda, oe[1]);
        i2c_ack_high = ack;
        gpio[0] = 1;
        #(i2c_high_clocks * TICK);
        if (sda !== !ack || oe[1] !== ack)
            $fatal(1, "I2C ACK level changed while SCL was high for %02h", address_byte);
        i2c_ack_high = 0;
        gpio[0] = 0;
    endtask

    task automatic i2c_read_byte(input [7:0] expected, input bit ack);
        reg [7:0] received;
        gpio[1] = 1;
        for (integer b = 7; b >= 0; b--) begin
            #(i2c_low_clocks * TICK);
            gpio[0] = 1;
            received[b] = sda;
            #(i2c_high_clocks * TICK);
            if (sda !== received[b])
                $fatal(1, "I2C data bit %0d changed while SCL was high", b);
            gpio[0] = 0;
        end
        if (received !== expected)
            $fatal(1, "I2C data mismatch: got %02h expected %02h", received, expected);

        gpio[1] = !ack;
        #(i2c_low_clocks * TICK);
        if (sda !== !ack || oe[1] !== 0)
            $fatal(1, "I2C target drove SDA in the controller ACK/NAK slot");
        gpio[0] = 1;
        #(i2c_high_clocks * TICK);
        gpio[0] = 0;
    endtask

    task automatic i2c_read;
        integer expected_byte, target_address;
        i2c_timing();
        if (!$value$plusargs("i2c_byte=%h", expected_byte))
            expected_byte = 8'h28;
        if (!$value$plusargs("i2c_address=%h", target_address))
            target_address = 7'h42;

        gpio[1:0] = 2'b11;
        use_i2c_bus = 1;
        load_i2c_rules();
        write_reg(8'h00, 1);
        repeat (4) @(negedge clk);

        i2c_start();
        i2c_address({target_address[6:0] ^ 7'h01, 1'b1}, 0);
        i2c_start();
        i2c_address({target_address[6:0], 1'b0}, 0);
        i2c_start();
        i2c_address({target_address[6:0], 1'b1}, 1);
        i2c_read_byte(expected_byte[7:0], 1);
        i2c_read_byte(expected_byte[7:0], 0);
        i2c_stop();
        expect_reg(8'h01, 1);

        i2c_start();
        i2c_address({target_address[6:0], 1'b1}, 1);
        i2c_read_byte(expected_byte[7:0], 0);
        i2c_stop();
        expect_reg(8'h01, 1);
        write_reg(8'h00, 2);

        $display("I2C PASS address=0x%02h data=0x%02h clocks high=%0d low=%0d",
                 target_address[6:0], expected_byte[7:0], i2c_high_clocks, i2c_low_clocks);
    endtask

    task automatic i2c_with_uart;
        uart_timing();
        i2c_timing();
        gpio[1:0] = 2'b11;
        gpio[7] = 1;
        use_i2c_bus = 1;
        load_uart_rules();
        write_reg(8'h00, 1);
        write_reg(8'h10, 1);
        wait (oe[4] === 1 && out[4] === 1);
        fork
            begin
                i2c_start();
                i2c_address(8'h85, 1);
                if (!uart_tx_active)
                    $fatal(1, "I2C address ACK did not overlap a UART frame");
                i2c_read_byte(8'ha7, 1);
                i2c_read_byte(8'ha7, 0);
                i2c_stop();
            end
            begin
                for (integer index = 0; index < 4; index++)
                    expect_uart_tx_byte(UART_TX_PRELOAD[index*8+:8]);
            end
        join
        expect_reg(8'h01, 1);
        expect_reg(8'h16, 0);
        write_reg(8'h00, 2);
        write_reg(8'h10, 2);
        $display("I2C UART PASS 2 read bytes and 4 UART frames clocks high=%0d low=%0d",
                 i2c_high_clocks, i2c_low_clocks);
    endtask


    // Replay the PIO program one sysclk tick at a time. Read the values
    // captured two ticks earlier, before advancing the input synchronizer.
    task automatic controller_replay;
        reg [4:0] rows [0:35000];
        reg [1:0] meta, sync;
        reg [7:0] taken;
        integer fd, n, cycles;
        string trace, output_file;
        if (!$value$plusargs("pio_cycles=%d", cycles) || cycles < 1 || cycles > 35001 ||
            !$value$plusargs("pio_trace=%s", trace) || !$value$plusargs("pio_reply=%s", output_file))
            $fatal(1, "Missing or invalid controller trace arguments");
        gpio[3] = 1;
        load_spi_rules();
        expect_reg(8'h05, 32'h3135);
        write_reg(0, 1);
        fd = $fopen(output_file, "w");
        if (fd == 0) $fatal(1, "Cannot open reply file");
        $readmemh(trace, rows, 0, cycles - 1);
        n = 0;
        for (integer i = 0; i < cycles; i++) begin
            gpio[3:0] = rows[i][3:0];
            if (rows[i][4]) begin
                if (sync[1] !== 1'b1 || ^sync === 1'bx) $fatal(1, "Invalid MISO");
                taken = {taken[6:0], sync[0]};
                n++;
                if (n % 8 == 0) $fdisplay(fd, "%02h", taken);
            end
            sync = meta;
            meta = {enable_pads[1], output_pads[1]};
            #(TICK/2);
        end
        $fclose(fd);
        #(10*TICK);
        expect_reg(8'h06, 0);
        expect_reg(8'h04, 4256);
        if (n != 2128 || enable_pads[1] !== 0) $fatal(1, "Incomplete SPI burst");
        write_reg(0, 2);
        $display("PIO REPLAY PASS bits=%0d pad_ps=%0d", n, pad_ps);
    endtask

    task automatic autonomous_link_replay;
        string trace, output_file, image;
        integer program_fd, address, data, mode;
        integer input_fd, output_fd, level, cycles, cycle_ps, scanned;
        reg [31:0] config_word, timeout_word, status, dropped, report, stamp;
        if (!$value$plusargs("link_trace=%s", trace) ||
            !$value$plusargs("link_reply=%s", output_file) ||
            !$value$plusargs("link_cycle_ps=%d", cycle_ps) || cycle_ps < 1 ||
            !$value$plusargs("link_config=%h", config_word) ||
            !$value$plusargs("link_timeout=%h", timeout_word))
            $fatal(1, "Missing or invalid Autonomous Link replay arguments");
        input_fd = $fopen(trace, "r");
        output_fd = $fopen(output_file, "w");
        if (!input_fd || !output_fd) $fatal(1, "Cannot open Autonomous Link replay files");

        mode = $value$plusargs("hybrid_image=%s", image) ? 1 : 2;
        write_reg(8'h38, mode);
        expect_reg(8'h38, mode);
        expect_reg(8'h41, 0);
        if (oe[0] !== 0) $fatal(1, "Receiver did not release GPIO0");
        check_receive_pin = 1;
        gpio[0] = 1;
        if (mode == 1) begin
            write_reg(0, 2);
            write_reg(8'h40, 2);
            program_fd = $fopen(image, "r");
            if (!program_fd) $fatal(1, "Missing hybrid program");
            while ($fscanf(program_fd, "%h %h", address, data) == 2)
                write_reg(address[7:0], data);
            if (!$feof(program_fd)) $fatal(1, "Bad hybrid image");
            $fclose(program_fd);
        end else begin
            write_reg(8'h42, config_word);
            write_reg(8'h43, timeout_word);
        end
        write_reg(8'h40, 1);
        expect_reg(8'h41, 1);
        if (mode == 1) #(1200000000); // 1.2 ms DMA priming delay
        scanned = $fscanf(input_fd, "%d %d", level, cycles);
        while (scanned == 2) begin
            if (level < 0 || level > 1 || cycles < 1)
                $fatal(1, "Invalid Autonomous Link waveform");
            gpio[0] = level[0];
            #(64'(cycles) * cycle_ps);
            scanned = $fscanf(input_fd, "%d %d", level, cycles);
        end
        if (!$feof(input_fd)) $fatal(1, "Invalid Autonomous Link trace %s", trace);
        $fclose(input_fd);

        write_reg(8'h40, 2);
        read_reg(8'h46, dropped);
        $fdisplay(output_fd, "%08h", dropped);
        read_reg(8'h41, status);
        for (integer i = 0; i < 64 && status[1]; i++) begin
            read_reg(8'h45, report);
            read_reg(8'h48, stamp);
            $fdisplay(output_fd, "%08h %08h", stamp, report);
            read_reg(8'h41, status);
        end
        $fclose(output_fd);
        if (status !== 0) $fatal(1, "Receiver did not stop and drain: %h", status);
        write_reg(8'h38, 0);
        expect_reg(8'h38, 0);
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
        if ($test$plusargs("controller")) begin
            controller_replay();
        end else if ($test$plusargs("autonomous_link")) begin
            autonomous_link_replay();
        end else if ($test$plusargs("exchange_guards")) begin
            exchange_guards();
        end else if ($value$plusargs("spi_mode=%d", spi_mode)) begin
            spi_lsb = $test$plusargs("spi_lsb");
            if (!$value$plusargs("spi_half_ps=%d", spi_half_ps))
                $fatal(1, "Set +spi_half_ps for an SPI test");
            if ($test$plusargs("lookahead"))
                lookahead_test(spi_mode, spi_half_ps);
            else if ($test$plusargs("spi_phase_sweep")) begin
                for (integer phase = 0; phase < 16; phase++)
                    spi_continuous(spi_mode, spi_half_ps, 0, 50 + TICK*phase/16);
                $display("SPI PHASE SWEEP PASS mode=%0d phases=16 select_clocks=%0d", spi_mode, SPI_SELECT_CLOCKS);
            end else if ($test$plusargs("spi_continuous"))
                spi_continuous(spi_mode, spi_half_ps, $test$plusargs("short_host"), 50);
            else
                spi_target(spi_mode, spi_half_ps);
        end else if ($test$plusargs("uart_test")) begin
            uart_receive();
        end else if ($test$plusargs("uart_start_test")) begin
            uart_start_glitches();
        end else if ($test$plusargs("uart_tx_test")) begin
            uart_transmit();
        end else if ($test$plusargs("uart_echo_test")) begin
            uart_echo();
        end else if ($test$plusargs("i2c_uart_test")) begin
            i2c_with_uart();
        end else if ($test$plusargs("onewire_test")) begin
            onewire_presence();
        end else if ($test$plusargs("i2c_test")) begin
            i2c_read();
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
            #(16*(64'd8_000*TICK + 64'd512*sweep_half));
        else if ($test$plusargs("uart_start_test"))
            #(64'd1_000_000*TICK);  // Covers the randomized 9600-baud run.
        else
            #(64'd390_000*TICK);    // 6.5 ms covers five UART frames at 9600 baud.
        $fatal(1, "Test timed out");
    end
endmodule

`default_nettype wire
