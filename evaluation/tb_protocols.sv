`timescale 1ns/1ps
`default_nettype none

`ifndef PROTOCOL_TOP
`define PROTOCOL_TOP tt_um_js_protocol_emulator
`endif

module tb_protocols;
    parameter integer CLOCK_HZ = 60_000_000;
    localparam integer UART_TICKS = (CLOCK_HZ + 57_600) / 115_200;
    localparam integer TICK_NS = 10;
    localparam [7:0] CONTROL = 8'h00, STATUS = 8'h01, PROGRAM_ADDR = 8'h02,
                     PROGRAM_DATA = 8'h03, TX = 8'h04, RX = 8'h05;

    reg clk = 0;
    always #(TICK_NS / 2) clk = ~clk;

    reg rst_n = 0, ena = 1;
    reg [7:0] ui = 0;
    wire [7:0] uo, out, oe;
    tri1 [7:0] pins;
    reg [7:0] peer_value = 0, peer_oe = 0;
    bit check_i2c_target, check_i2c_high, high_sda;
    bit check_presence, require_dq_released;
    genvar g;
    generate for (g = 0; g < 8; g = g + 1) begin : pads
        assign pins[g] = oe[g] ? out[g] : 1'bz;
        assign pins[g] = peer_oe[g] ? peer_value[g] : 1'bz;
    end endgenerate

    always @(out or oe)
        if (check_i2c_target && (oe[0] !== 0 || (oe[1] === 1 && out[1] !== 0)))
            $fatal(1, "I2C target must release SCL and only pull SDA low");

    always @(pins[1])
        if (check_i2c_high && pins[1] !== high_sda)
            $fatal(1, "Target SDA moved during SCL high");
    always @(out[6] or oe[6]) begin
        if (check_presence && oe[6] === 1 && out[6] !== 0)
            $fatal(1, "1-Wire target drives DQ high");
        if (require_dq_released && oe[6] !== 0)
            $fatal(1, "1-Wire target drove DQ after a short reset");
    end

    `PROTOCOL_TOP dut (
        .clk(clk), .rst_n(rst_n), .ena(ena), .ui_in(ui), .uo_out(uo),
        .uio_in(pins), .uio_out(out), .uio_oe(oe)
    );

    task automatic exchange(input bit first, input [3:0] data, output [3:0] reply);
        bit next_request;
        begin
            @(negedge clk);
            next_request = !ui[4];
            ui[5] = first;
            ui[3:0] = data;
            repeat (2) @(negedge clk);
            ui[4] = next_request;
            wait (uo[4] === next_request);
            #1;
            reply = uo[3:0];
        end
    endtask

    task automatic write_reg(input [7:0] address, input [31:0] value);
        reg [3:0] unused;
        begin
            exchange(1, 4'h1, unused);
            exchange(0, address[3:0], unused);
            exchange(0, address[7:4], unused);
            for (integer i = 0; i < 8; i++)
                exchange(0, value[4*i +: 4], unused);
        end
    endtask

    task automatic read_reg(input [7:0] address, output [31:0] value);
        reg [3:0] unused, nibble;
        begin
            exchange(1, 4'h0, unused);
            exchange(0, address[3:0], unused);
            exchange(0, address[7:4], unused);
            for (integer i = 0; i < 8; i++) begin
                exchange(0, 4'h0, nibble);
                value[4*i +: 4] = nibble;
            end
        end
    endtask

    task automatic expect_rx(input [7:0] byte_value);
        reg [31:0] status, received;
        begin
            status = 0;
            while (!status[2]) begin
                read_reg(STATUS, status);
                if (status[3]) $fatal(1, "Fault while waiting for RX byte %02x", byte_value);
            end
            read_reg(RX, received);
            if (received[7:0] !== byte_value)
                $fatal(1, "RX byte %02x, expected %02x", received[7:0], byte_value);
        end
    endtask

    task automatic expect_no_fault;
        reg [31:0] status;
        begin
            read_reg(STATUS, status);
            if (status[3] !== 1'b0) $fatal(1, "Unexpected fault 0x%08x", status);
        end
    endtask

    task automatic reset_board;
        begin
            @(negedge clk);
            rst_n = 0;
            ui = 0;
            peer_oe = 0;
            peer_value = 0;
            repeat (5) @(negedge clk);
            if (oe !== 8'h00 || uo !== 8'h00) $fatal(1, "Unsafe reset or stale ACK");
            rst_n = 1;
            repeat (6) @(negedge clk);
        end
    endtask

    task automatic load_program(input string path, input [7:0] base);
        integer file_handle, count, scan_result;
        reg [31:0] instruction;
        reg [31:0] status;
        begin
            read_reg(base + STATUS, status);
            if (status[3:0] !== 4'b0010) $fatal(1, "Unexpected post-reset status %x", status);
            file_handle = $fopen(path, "r");
            if (!file_handle) $fatal(1, "Could not open program %s", path);
            write_reg(base + PROGRAM_ADDR, 0);
            count = 0;
            scan_result = $fscanf(file_handle, "%h", instruction);
            while (scan_result == 1) begin
                write_reg(base + PROGRAM_DATA, instruction);
                count++;
                scan_result = $fscanf(file_handle, "%h", instruction);
            end
            if (!count || !$feof(file_handle)) $fatal(1, "Invalid program: %s", path);
            $fclose(file_handle);
        end
    endtask

    task automatic check_stopped;
        reg [31:0] status;
        begin
            write_reg(CONTROL, 2);
            read_reg(STATUS, status);
            if (status[0] !== 1'b0 || oe !== 8'h00)
                $fatal(1, "STOP left the core running or a pin driven");
        end
    endtask

    task automatic i2c_target_transaction(input [7:0] address_byte);
        localparam integer HALF = (CLOCK_HZ / 200_000) * TICK_NS;
        bit addressed;
        reg [7:0] payload;
        reg [31:0] status, address;
        addressed = address_byte == 8'h85;
        check_i2c_target = 1;
        fork
            begin
                // SCL and SDA use only release and pull-low operations.
                #(HALF);
                peer_oe[1] = 1;
                #(HALF);
                peer_oe[0] = 1;
                for (integer bit_index = 7; bit_index >= 0; bit_index--) begin
                    peer_oe[1] = !address_byte[bit_index];
                    #(HALF);
                    peer_oe[0] = 0;
                    #(HALF);
                    peer_oe[0] = 1;
                end
                peer_oe[1] = 0;
                #(HALF);
                if (pins[1] !== !addressed || oe[1] !== addressed)
                    $fatal(1, "Wrong ACK for address byte %h, SDA=%b OE=%b", address_byte, pins[1], oe[1]);
                high_sda = !addressed;
                check_i2c_high = 1;
                peer_oe[0] = 0;
                #(HALF);
                if (pins[1] !== !addressed || oe[0] !== 0)
                    $fatal(1, "ACK did not hold through SCL high");
                check_i2c_high = 0;
                peer_oe[0] = 1;
                if (addressed) begin
                    for (integer bit_index = 7; bit_index >= 0; bit_index--) begin
                        #(HALF);
                        peer_oe[0] = 0;
                        payload[bit_index] = pins[1];
                        high_sda = pins[1];
                        check_i2c_high = 1;
                        #(HALF);
                        if (pins[1] !== payload[bit_index])
                            $fatal(1, "Target data moved during SCL high");
                        check_i2c_high = 0;
                        peer_oe[0] = 1;
                    end
                    if (payload !== 8'ha7) $fatal(1, "Expected target data a7, got %h", payload);
                    #(HALF);
                    if (oe[1] !== 0) $fatal(1, "Target drove through controller NACK");
                    peer_oe[0] = 0;
                    #(HALF);
                    peer_oe[0] = 1;
                end
                peer_oe[1] = 1;
                #(HALF);
                peer_oe[0] = 0;
                #(HALF);
                peer_oe[1] = 0;
            end
            begin
                do read_reg(STATUS, status); while (status[2] !== 1);
                read_reg(RX, address);
                if (address[7:0] !== address_byte)
                    $fatal(1, "Host saw %h instead of %h", address[7:0], address_byte);
                write_reg(TX, address[7:0] == 8'h85 ? 32'h00 : 32'hff);
                if (address[7:0] == 8'h85)
                    write_reg(TX, 32'ha7);
            end
        join
        expect_no_fault();
    endtask

    task automatic onewire_presence;
        localparam integer MODEL_US = (CLOCK_HZ / 1_000_000) * TICK_NS;
        time reset_end, presence_start, start_delay, pulse_width;

        check_presence = 1;
        write_reg(CONTROL, 1);
        #(5 * MODEL_US);
        peer_oe[6] = 1;
        #(100 * MODEL_US);
        require_dq_released = 1;
        peer_oe[6] = 0;
        #(550 * MODEL_US);
        require_dq_released = 0;

        for (integer attempt = 0; attempt < 2; attempt++) begin
            peer_oe[6] = 1;
            #((attempt == 0 ? 480 : 600) * MODEL_US);
            peer_oe[6] = 0;
            reset_end = $time;
            #1;
            if (pins[6] !== 1 || oe[6] !== 0)
                $fatal(1, "1-Wire target drove before the presence window");
            wait (pins[6] === 0);
            presence_start = $time;
            wait (pins[6] === 1);
            start_delay = presence_start - reset_end;
            pulse_width = $time - presence_start;
            if (start_delay < 15*MODEL_US || start_delay > 60*MODEL_US ||
                pulse_width < 60*MODEL_US || pulse_width > 240*MODEL_US)
                $fatal(1, "1-Wire presence delay=%0t width=%0t", start_delay, pulse_width);
            $display("METRIC onewire delay_us=%0.3f width_us=%0.3f",
                     real'(start_delay) / MODEL_US, real'(pulse_width) / MODEL_US);
            #(40 * MODEL_US);
        end
    endtask
    task automatic usb_nak_tx;
        localparam [15:0] NAK_SYMBOLS = 16'b1010101100111001;
        localparam [1:0] J = 2'b01, K = 2'b10, SE0 = 2'b00;
        reg [1:0] expected;

        peer_oe[2] = 1;
        write_reg(CONTROL, 1);
        for (integer attempt = 0; attempt < 3; attempt++) begin
            repeat (10) begin
                @(negedge clk);
                if (oe !== 0) $fatal(1, "USB shifter drove before the trigger");
            end
            #(attempt * TICK_NS / 3);
            peer_value[2] = 1;
            wait (oe[0] === 1);
            peer_value[2] = 0;
            for (integer symbol = 0; symbol < 19; symbol++) begin
                if (symbol < 16)
                    expected = NAK_SYMBOLS[15-symbol] ? K : J;
                else
                    expected = symbol == 18 ? J : SE0;
                repeat (40) begin
                    @(negedge clk);
                    if (pins[1:0] !== expected || oe !== 8'h03)
                        $fatal(1, "Wrong USB TX symbol %0d, pads=%b drive=%h", symbol, pins[1:0], oe);
                end
            end
            @(negedge clk);
            if (oe !== 0) $fatal(1, "USB shifter did not release both pins after EOP");
        end
        expect_no_fault();
        $display("METRIC usb_nak_tx replies=3 cycles_per_symbol=40 symbols_per_reply=19");
    endtask

    task automatic uart_tx_wire(input [7:0] expected);
        begin
            @(negedge pins[0]);
            #(TICK_NS * UART_TICKS / 2);
            if (pins[0] !== 1'b0 || !oe[0]) $fatal(1, "UART TX invalid start bit");
            for (integer b = 0; b < 8; b++) begin
                #(TICK_NS * UART_TICKS);
                if (pins[0] !== expected[b] || !oe[0])
                    $fatal(1, "UART TX bit %0d was %b, expected %b", b, pins[0], expected[b]);
            end
            #(TICK_NS * UART_TICKS);
            if (pins[0] !== 1'b1) $fatal(1, "UART TX invalid stop bit");
        end
    endtask

    task automatic uart_rx_wire(input [7:0] data, input integer bit_ticks);
        begin
            #3;
            peer_oe[1] = 1;
            peer_value[1] = 1;
            #(TICK_NS * bit_ticks);
            if (oe[1] !== 0) $fatal(1, "UART RX drove the input pin");
            peer_value[1] = 0;
            #(TICK_NS * bit_ticks);
            for (integer b = 0; b < 8; b++) begin
                peer_value[1] = data[b];
                #(TICK_NS * bit_ticks);
            end
            peer_value[1] = 1;
            #(TICK_NS * bit_ticks);
        end
    endtask

    localparam [31:0] SPI_TX = 32'h81a63cd2, SPI_RX = 32'h59c307e6;
    task automatic spi_peer(input integer mode);
        bit cpol, cpha;
        integer gap, min_gap, max_gap;
        time last_edge, frame_start;
        begin
            cpol = mode[1];
            cpha = mode[0];
            @(negedge pins[3]);
            frame_start = $time;
            #1;
            if (pins[0] !== cpol) $fatal(1, "SPI mode %0d wrong CPOL at CS", mode);
            peer_oe[2] = 1;
            if (!cpha) peer_value[2] = SPI_RX[31];
            min_gap = 1000000;
            max_gap = 0;
            last_edge = 0;
            for (integer b = 31; b >= 0; b--) begin
                for (integer edge_index = 0; edge_index < 2; edge_index++) begin
                    @(pins[0] or posedge pins[3]);
                    if (pins[3] !== 1'b0) $fatal(1, "SPI CS released within the 32-bit burst");
                    if (last_edge != 0) begin
                        gap = integer'(($time - last_edge) / TICK_NS);
                        if (gap < min_gap) min_gap = gap;
                        if (gap > max_gap) max_gap = gap;
                    end
                    last_edge = $time;
                    #1;
                    if (pins[0] !== (edge_index == 0 ? !cpol : cpol))
                        $fatal(1, "SPI mode %0d expected alternating SCK", mode);
                    if (oe[2] !== 0) $fatal(1, "SPI saw controller drive MISO");
                    if (edge_index == int'(cpha)) begin
                        if (pins[1] !== SPI_TX[b])
                            $fatal(1, "SPI mode %0d MOSI bit %0d was %b, expected %b", mode, b, pins[1], SPI_TX[b]);
                    end else if (cpha) begin
                        peer_value[2] = SPI_RX[b];
                    end else if (b > 0) begin
                        peer_value[2] = SPI_RX[b-1];
                    end
                end
            end
            @(pins[0] or posedge pins[3]);
            if (pins[3] !== 1'b1) $fatal(1, "SPI sent an extra clock before releasing CS");
            peer_oe[2] = 0;
            $display("METRIC spi_mode=%0d half_min=%0d half_max=%0d frame_cycles=%0d", mode,
                     min_gap, max_gap, ($time-frame_start)/TICK_NS);
        end
    endtask

    bit watch_open_drain = 0;
    always @(negedge clk) begin
        if (watch_open_drain && ((out[1:0] & oe[1:0]) !== 2'b00))
            $fatal(1, "I2C used push-pull high or unknown output drive");
    end

    integer low_min, high_min, bit_period_min;
    time scl_rise, scl_fall, previous_scl_rise;
    bit scl_high_sda_oe;
    task automatic sample_i2c_bit(output bit sampled);
        integer width;
        begin
            @(posedge pins[0]);
            scl_rise = $time;
            if (scl_fall != 0) begin
                width = integer'((scl_rise - scl_fall) / TICK_NS);
                if (width < low_min) low_min = width;
            end
            if (previous_scl_rise != 0) begin
                width = integer'((scl_rise - previous_scl_rise) / TICK_NS);
                if (width < bit_period_min) bit_period_min = width;
            end
            previous_scl_rise = scl_rise;
            #2;
            if (pins[1] !== 0 && pins[1] !== 1) $fatal(1, "I2C SDA contention");
            sampled = pins[1];
            scl_high_sda_oe = oe[1];
            @(negedge pins[0]);
            scl_fall = $time;
            width = integer'((scl_fall - scl_rise) / TICK_NS);
            if (width < high_min) high_min = width;
            #1;
        end
    endtask

    task automatic i2c_start;
        begin
            @(negedge pins[1]);
            while (pins[0] !== 1'b1) @(negedge pins[1]);
            @(negedge pins[0]);
            scl_fall = $time;
            previous_scl_rise = 0;
            #1;
        end
    endtask

    task automatic i2c_receive(input [7:0] expected, input bit nak);
        bit sampled;
        reg [7:0] actual;
        begin
            for (integer b = 7; b >= 0; b--) begin
                sample_i2c_bit(sampled);
                actual[b] = sampled;
            end
            if (actual !== expected) $fatal(1, "I2C byte %02x, expected %02x", actual, expected);
            peer_oe[1] = !nak;
            sample_i2c_bit(sampled);
            if (scl_high_sda_oe !== 0 || sampled !== nak)
                $fatal(1, "I2C controller failed to release SDA for peer ACK/NACK");
            peer_oe[1] = 0;
        end
    endtask

    task automatic i2c_send(input [7:0] data);
        bit sampled;
        begin
            for (integer b = 7; b >= 0; b--) begin
                peer_oe[1] = !data[b];
                sample_i2c_bit(sampled);
                if (scl_high_sda_oe !== 0 || sampled !== data[b])
                    $fatal(1, "I2C controller drove SDA during data read");
            end
            peer_oe[1] = 0;
            sample_i2c_bit(sampled);
            if (!sampled) $fatal(1, "I2C single-byte read did not NACK the final byte");
        end
    endtask

    task automatic i2c_stretch;
        begin
            @(negedge pins[0]);
            #2;
            peer_oe[0] = 1;
            wait (oe[0] === 0);
            repeat (CLOCK_HZ / 300_000) begin
                @(negedge clk);
                if (oe[0] !== 0) $fatal(1, "I2C master advanced while target stretched SCL");
            end
            #2;
            peer_oe[0] = 0;
        end
    endtask

    task automatic i2c_peer(input [6:0] address, input [7:0] register_index,
                             input [7:0] read_value, input bit reject_address);
        begin
            watch_open_drain = 1;
            low_min = 1000000;
            high_min = 1000000;
            bit_period_min = 1000000;
            i2c_start();
            i2c_receive({address, 1'b0}, reject_address);
            if (!reject_address) begin
                i2c_receive(register_index, 0);
                i2c_start();
                i2c_receive({address, 1'b1}, 0);
                i2c_send(read_value);
            end
            @(posedge pins[1]);
            while (pins[0] !== 1'b1) @(posedge pins[1]);
            if (low_min < (CLOCK_HZ * 13 / 10_000_000) ||
                high_min < (CLOCK_HZ * 6 / 10_000_000) ||
                bit_period_min < CLOCK_HZ / 400_000)
                $fatal(1, "I2C Fast-mode timing too short: low=%0d high=%0d period=%0d",
                       low_min, high_min, bit_period_min);
            $display("METRIC i2c_nack=%0d low_min=%0d high_min=%0d period_min=%0d",
                     reject_address, low_min, high_min, bit_period_min);
            watch_open_drain = 0;
        end
    endtask

    task automatic pulse_peer(input bit with_blocked_lane);
        time external_edge, pulse_start;
        integer latency, min_latency, max_latency;
        reg [31:0] lane_data;
        begin
            wait (oe[4] && pins[4] === 1'b0);
            min_latency = 1000000;
            max_latency = 0;
            for (integer i = 0; i < 8; i++) begin
                repeat (10) @(negedge clk);
                #(1 + i + (i >= 4));
                external_edge = $time;
                peer_value[6] = 1;
                @(posedge pins[4]);
                pulse_start = $time;
                latency = integer'(pulse_start - external_edge);
                if (latency > 6 * TICK_NS) $fatal(1, "Pulse response exceeded six cycles");
                if (latency < min_latency) min_latency = latency;
                if (latency > max_latency) max_latency = latency;
                @(negedge pins[4]);
                if ($time - pulse_start != 12 * TICK_NS)
                    $fatal(1, "Wrong pulse width: %0d timing units", $time - pulse_start);
                if (with_blocked_lane && (pins[5] !== 0 || oe[5] !== 1))
                    $fatal(1, "Blocked PIO lane lost its owned pin");
                peer_value[6] = 0;
            end
            if (with_blocked_lane) begin
                read_reg(8'h18, lane_data);
                if (lane_data[19:0] !== (20'd1 << 14))
                    $fatal(1, "PIO peer lane left the empty FIFO wait or faulted");
                write_reg(8'h14, 8'hd7);
                read_reg(8'h15, lane_data);
                if (lane_data[7:0] !== 8'hd7) $fatal(1, "PIO lane failed to resume from FIFO wait");
                write_reg(8'h10, 2);
            end
            $display("METRIC pulse_edges=8 pulse_width_cycles=12 raw_latency_min=%0d/%0d raw_latency_max=%0d/%0d blocked_lane=%0d",
                     min_latency, TICK_NS, max_latency, TICK_NS, with_blocked_lane);
        end
    endtask

    localparam [15:0] FRAMED_TX = 16'h54a2, FRAMED_RX = 16'h269b;
    task automatic framed_peer;
        time rise, fall;
        bit outgoing, incoming;
        begin
            wait (oe[6] && pins[6] === 0);
            fall = 0;
            for (integer word_index = 0; word_index < 2; word_index++) begin
                for (integer cell_index = 0; cell_index < 10; cell_index++) begin
                    outgoing = cell_index == 0 ? 1'b0 : cell_index == 9 ? 1'b1 :
                               FRAMED_TX[word_index * 8 + cell_index - 1];
                    incoming = cell_index == 0 ? 1'b1 : cell_index == 9 ? 1'b0 :
                               FRAMED_RX[word_index * 8 + cell_index - 1];
                    @(posedge pins[6]);
                    rise = $time;
                    if (fall != 0 && rise - fall != 9 * TICK_NS)
                        $fatal(1, "Framed link missed its low phase at cell %0d", cell_index);
                    #1;
                    if (pins[7] !== outgoing || oe[7] !== !outgoing || (out[7] && oe[7]))
                        $fatal(1, "Framed link sent incorrect open-drain cell %0d", cell_index);
                    if (oe[5] !== 0) $fatal(1, "Framed link drove the configured sample input");
                    peer_value[5] = incoming;
                    @(negedge pins[6]);
                    fall = $time;
                    if (fall - rise != 5 * TICK_NS)
                        $fatal(1, "Framed link missed its high phase at cell %0d", cell_index);
                end
            end
            $display("METRIC framed_words=2 cells_per_word=10 low_cycles=9 high_cycles=5");
        end
    endtask

    string program_path;
    string block_path;
    string trial;
    integer mode;
    bit with_blocked_lane;
    reg [31:0] status;
    initial begin
        if (!$value$plusargs("trial=%s", trial) || !$value$plusargs("program=%s", program_path))
            $fatal(1, "Set +trial and +program");
        reset_board();
        if ($test$plusargs("resident_controller")) begin
            write_reg(8'h38, 1);
            read_reg(8'h38, status);
            if (status !== 1) $fatal(1, "Controller selection failed while stopped");
        end
        load_program(program_path, 0);
        if (trial == "controller_switch") begin
            write_reg(CONTROL, 1);
            read_reg(STATUS, status);
            if (status[0] !== 1) $fatal(1, "Controller did not start");
            write_reg(8'h38, 0);
            read_reg(8'h38, status);
            if (status !== 1) $fatal(1, "A running controller lost control of the pins");
            check_stopped();
            write_reg(8'h38, 0);
            read_reg(8'h38, status);
            if (status !== 0) $fatal(1, "Resident selection failed after STOP");
            write_reg(CONTROL, 1);
            write_reg(8'h38, 1);
            read_reg(8'h38, status);
            if (status !== 0) $fatal(1, "A running resident lane lost control of the pins");
            check_stopped();
            write_reg(8'h38, 1);
            read_reg(8'h38, status);
            if (status !== 1) $fatal(1, "Controller selection failed after resident STOP");
        end else if (trial == "pulse") begin
            with_blocked_lane = $value$plusargs("block=%s", block_path);
            if (with_blocked_lane) begin
                write_reg(8'h20, 32'h3020);
                load_program(block_path, 8'h10);
                write_reg(8'h10, 1);
            end
            peer_oe[6] = 1;
            peer_value[6] = 0;
            fork
                write_reg(CONTROL, 1);
                pulse_peer(with_blocked_lane);
            join
            expect_no_fault();
        end else if (trial == "framed") begin
            write_reg(TX, {24'h0, FRAMED_TX[7:0]});
            write_reg(TX, {24'h0, FRAMED_TX[15:8]});
            peer_oe[5] = 1;
            fork
                write_reg(CONTROL, 1);
                framed_peer();
            join
            expect_rx(FRAMED_RX[7:0]);
            expect_rx(FRAMED_RX[15:8]);
            expect_no_fault();
        end else if (trial == "i2c_target_read" || trial == "i2c_target_nack" || trial == "i2c_target_write") begin
            write_reg(CONTROL, 1);
            i2c_target_transaction(trial == "i2c_target_read" ? 8'h85 :
                                   trial == "i2c_target_write" ? 8'h84 : 8'h87);
        end else if (trial == "onewire_presence") begin
            onewire_presence();
        end else if (trial == "usb_nak_tx") begin
            usb_nak_tx();
        end else if (trial == "uart_tx") begin
            write_reg(TX, 8'hd2);
            fork
                write_reg(CONTROL, 1);
                uart_tx_wire(8'hd2);
            join
            expect_no_fault();
        end else if (trial == "uart_rx") begin
            write_reg(CONTROL, 1);
            uart_rx_wire(8'h3a, UART_TICKS + (UART_TICKS / 50));
            expect_rx(8'h3a);
            expect_no_fault();
        end else if (trial == "spi") begin
            if (!$value$plusargs("mode=%d", mode)) $fatal(1, "Set +mode");
            for (integer b = 3; b >= 0; b--) write_reg(TX, {24'h0, SPI_TX[8*b +: 8]});
            fork
                write_reg(CONTROL, 1);
                spi_peer(mode);
            join
            for (integer b = 3; b >= 0; b--) expect_rx(SPI_RX[8*b +: 8]);
            expect_no_fault();
        end else if (trial == "i2c_read") begin
            write_reg(TX, 8'h39);
            write_reg(TX, 8'h5b);
            fork
                write_reg(CONTROL, 1);
                i2c_peer(7'h39, 8'h5b, 8'ha6, 0);
                i2c_stretch();
            join
            expect_rx(8'ha6);
            expect_no_fault();
        end else if (trial == "i2c_nack") begin
            write_reg(TX, 8'h50);
            write_reg(TX, 8'h04);
            fork
                write_reg(CONTROL, 1);
                i2c_peer(7'h50, 8'h04, 0, 1);
            join
            read_reg(STATUS, status);
            if (status[3:2] !== 2'b10) $fatal(1, "I2C address NACK was not surfaced as a fault: %x", status);
        end else begin
            $fatal(1, "Unknown trial %s", trial);
        end
        check_stopped();
        $display("PASS %s at %0d Hz", trial, CLOCK_HZ);
        $finish;
    end

    initial begin
        #2_000_000;
        $fatal(1, "Trial %s timed out (pins=%x GPIO OE=%x)", trial, pins, oe);
    end
endmodule

`default_nettype wire
