module candidate_core (
    input wire clk, rst_n,
    input wire host_wr, host_rd,
    input wire [7:0] host_addr,
    input wire [31:0] host_wdata,
    output reg [31:0] host_rdata,
    input wire [7:0] gpio_in,
    output reg [7:0] gpio_out,
    output reg [7:0] gpio_oe,
    output wire busy
);
    localparam OP_HALT = 4'h0, OP_FORMAT = 4'h1,
               OP_FIRST = 4'h2, OP_SECOND = 4'h3,
               OP_PINS = 4'h4, OP_DELAY = 4'h5, OP_WAITPIN = 4'h6,
               OP_SHIFT = 4'h7, OP_JUMP = 4'h8, OP_JNACK = 4'h9,
               OP_LATCH = 4'ha, OP_SHIFTL = 4'hb, OP_PHASES = 4'hc,
               OP_ROUTE = 4'hd;

    localparam PROFILE_SYNC = 2'd0, PROFILE_OPEN_DRAIN = 2'd1,
               PROFILE_ASYNC = 2'd2, PROFILE_RAW = 2'd3;
    localparam EXECUTE = 3'd0, WAIT_DATA = 3'd1, WAIT_RX_START = 3'd2,
               FIRST = 3'd3, WAIT_CLOCK = 3'd4, SECOND = 3'd5,
               DELAY = 3'd6;

    reg [15:0] program_mem [0:31];
    reg [4:0] program_pointer, pc;
    wire [15:0] instruction = program_mem[pc];
    wire [3:0] opcode = instruction[15:12];
    wire [11:0] operand = instruction[11:0];

    reg [7:0] tx_mem [0:3], rx_mem [0:3];
    reg [1:0] tx_head, tx_tail, rx_head, rx_tail;
    reg [2:0] tx_count, rx_count;
    wire [7:0] tx_front = tx_mem[tx_head];
    wire tx_available = tx_count != 0;
    wire rx_pop = host_rd && host_addr == 8'h05 && rx_count != 0;
    wire rx_room = rx_count != 4 || rx_pop;

    wire stop_cmd = host_wr && host_addr == 8'h00 && host_wdata[1];
    wire start_cmd = host_wr && host_addr == 8'h00 && host_wdata[0] && !stop_cmd;

    reg running, pins_enabled;
    assign busy = running;
    reg [5:0] errors;
    reg [2:0] state;
    reg [1:0] profile;
    reg lsb_first, tx_from_fifo, save_rx;
    reg [2:0] width_minus_one;
    reg [11:0] first_ticks, second_ticks, ticks;
    reg [11:0] words_left;
    reg latched_source;
    reg [2:0] latch_transform;
    reg [7:0] latched_byte;
    reg [3:0] cell_index;
    reg [7:0] tx_shift, rx_shift;
    reg serial_clock, serial_data, auxiliary;
    reg nack;

    // Presets initialize these controls. PHASES and ROUTE set them independently.
    reg polarity, leading_launch, trailing_sample, wait_clock;
    reg prefix_enable, prefix_bit, qualify_prefix;
    reg has_tail, tail_bit;
    reg check_tail, expected_tail, negative_ack;
    reg clock_enable, clock_open_drain, data_enable, data_open_drain, select_enable;
    reg [2:0] clock_pin, data_pin, sample_pin;

    wire preset_sync = operand[1:0] == PROFILE_SYNC;
    wire preset_open_drain = operand[1:0] == PROFILE_OPEN_DRAIN;
    wire preset_async = operand[1:0] == PROFILE_ASYNC;
    wire preset_raw = operand[1:0] == PROFILE_RAW;
    wire need_tx = !latched_source && tx_from_fifo;
    wire qualified = prefix_enable && qualify_prefix;
    wire [7:0] latch_data = !latch_transform[2] ? latched_byte :
                            latch_transform[1] ? {latch_transform[0], latched_byte[7:1]} :
                                                 {latched_byte[6:0], latch_transform[0]};

    wire [7:0] word_data = latched_source ? latch_data : (need_tx ? tx_front : 8'hff);
    wire first_bit = prefix_enable ? prefix_bit :
                     (lsb_first ? word_data[0] : word_data[width_minus_one]);

    wire prefix_cell = prefix_enable && cell_index == 0;
    wire [3:0] last_payload = {1'b0, width_minus_one} + {3'b000, prefix_enable};
    wire [3:0] last_cell = last_payload + {3'b000, has_tail};
    wire payload_cell = cell_index <= last_payload && !prefix_cell;
    wire [7:0] advanced_tx = !payload_cell ? tx_shift :
                             (lsb_first ? tx_shift >> 1 : tx_shift << 1);
    wire current_bit = payload_cell
                      ? (lsb_first ? tx_shift[0] : tx_shift[width_minus_one])
                      : (prefix_cell ? prefix_bit : tail_bit);
    wire next_bit = cell_index == last_payload ? tail_bit :
                    (lsb_first ? advanced_tx[0] : advanced_tx[width_minus_one]);

    wire active = running && !stop_cmd && !start_cmd;
    wire timer_done = ticks == 0;
    wire first_edge = state == FIRST && timer_done;
    wire second_edge = state == SECOND && timer_done;
    wire sample_edge = trailing_sample ? second_edge : first_edge;
    wire sample_bit = gpio_in[sample_pin];
    wire [7:0] sampled_rx = lsb_first
                           ? (rx_shift >> 1) | ({7'b0, sample_bit} << width_minus_one)
                           : {rx_shift[6:0], sample_bit};
    wire word_done = second_edge && cell_index == last_cell;
    wire tail_mismatch = sample_edge && cell_index == last_cell &&
                         has_tail && check_tail && sample_bit != expected_tail;
    wire nack_now = nack || (negative_ack && tail_mismatch);
    wire rx_push = active && word_done && save_rx && rx_room;
    wire [7:0] rx_word = sample_edge && payload_cell ? sampled_rx : rx_shift;

    wire begin_word = state == WAIT_DATA && (!need_tx || tx_available);
    wire continue_word = word_done && words_left != 0 &&
                         (!save_rx || rx_room) && !nack_now &&
                         (!need_tx || tx_available);
    wire tx_pop = active && ((need_tx && (begin_word || continue_word)) ||
                  (state == EXECUTE && opcode == OP_LATCH && tx_available));
    wire tx_write = host_wr && host_addr == 8'h04;
    wire tx_push = tx_write && (tx_count != 4 || tx_pop);

    always @* begin
        host_rdata = 0;
        case (host_addr)
            8'h01: host_rdata[3:0] = {(|errors), rx_count != 0, tx_count != 4, running};
            8'h05: host_rdata[7:0] = rx_count != 0 ? rx_mem[rx_head] : 8'h00;
            8'h06: host_rdata[5:0] = errors;
            8'h07: host_rdata[5:0] = {rx_count, tx_count};
            default: host_rdata = 0;
        endcase
    end

    always @* begin
        gpio_out = 0;
        gpio_oe = 0;
        if (pins_enabled) begin
            if (clock_enable) begin
                gpio_out[clock_pin] = !clock_open_drain && serial_clock;
                gpio_oe[clock_pin] = !clock_open_drain || !serial_clock;
            end
            if (data_enable) begin
                gpio_out[data_pin] = !data_open_drain && serial_data;
                gpio_oe[data_pin] = !data_open_drain || !serial_data;
            end
            if (select_enable) begin
                gpio_out[3] = auxiliary;
                gpio_oe[3] = 1;
            end
        end
    end

    wire write_program = rst_n && host_wr && host_addr == 8'h03 && !running;
    wire write_tx_array = rst_n && tx_push;
    wire write_rx_array = rst_n && rx_push;
    wire unused_host_wdata = &{1'b0, host_wdata[31:16]};

    always @(posedge clk) begin
        if (write_program)
            program_mem[program_pointer] <= host_wdata[15:0];
        if (write_tx_array)
            tx_mem[tx_tail] <= host_wdata[7:0];
        if (write_rx_array)
            rx_mem[rx_tail] <= rx_word;
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            program_pointer <= 0;
            tx_head <= 0;
            tx_tail <= 0;
            rx_head <= 0;
            rx_tail <= 0;
            tx_count <= 0;
            rx_count <= 0;
        end else begin
            if (host_wr && host_addr == 8'h02)
                program_pointer <= host_wdata[4:0];
            else if (host_wr && host_addr == 8'h03 && !running)
                program_pointer <= program_pointer + 1'b1;

            if (tx_pop) tx_head <= tx_head + 1'b1;
            if (tx_push) tx_tail <= tx_tail + 1'b1;
            if (rx_pop) rx_head <= rx_head + 1'b1;
            if (rx_push) rx_tail <= rx_tail + 1'b1;

            case ({tx_push, tx_pop})
                2'b10: tx_count <= tx_count + 1'b1;
                2'b01: tx_count <= tx_count - 1'b1;
                default: begin end
            endcase
            case ({rx_push, rx_pop})
                2'b10: rx_count <= rx_count + 1'b1;
                2'b01: rx_count <= rx_count - 1'b1;
                default: begin end
            endcase
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            running <= 0;
            pins_enabled <= 0;
            errors <= 0;
            pc <= 0;
            state <= EXECUTE;
            profile <= 0;
            lsb_first <= 0;
            tx_from_fifo <= 0;
            save_rx <= 0;
            width_minus_one <= 0;
            first_ticks <= 0;
            second_ticks <= 0;
            ticks <= 0;
            words_left <= 0;
            latched_source <= 0;
            latch_transform <= 0;
            latched_byte <= 0;
            cell_index <= 0;
            tx_shift <= 0;
            rx_shift <= 0;
            serial_clock <= 0;
            serial_data <= 1;
            auxiliary <= 1;
            nack <= 0;
            polarity <= 0;
            leading_launch <= 0;
            trailing_sample <= 0;
            wait_clock <= 0;
            prefix_enable <= 0;
            prefix_bit <= 0;
            qualify_prefix <= 0;
            has_tail <= 0;
            tail_bit <= 0;
            check_tail <= 0;
            expected_tail <= 0;
            negative_ack <= 0;
            clock_enable <= 0;
            clock_open_drain <= 0;
            data_enable <= 0;
            data_open_drain <= 0;
            select_enable <= 0;
            clock_pin <= 0;
            data_pin <= 1;
            sample_pin <= 2;
        end else begin
            if (tx_write && !tx_push)
                errors[4] <= 1;
            if (stop_cmd) begin
                running <= 0;
                pins_enabled <= 0;
                state <= EXECUTE;
            end else if (start_cmd) begin
                running <= 1;
                pins_enabled <= 0;
                errors <= 0;
                pc <= 0;
                state <= EXECUTE;
                nack <= 0;
            end else if (running) begin
                if (tail_mismatch) begin
                    if (negative_ack) begin
                        nack <= 1;
                        errors[2] <= 1;
                    end else begin
                        errors[3] <= 1;
                    end
                end
                case (state)
                    EXECUTE: begin
                        pc <= pc + 1'b1;
                        case (opcode)
                            OP_HALT: running <= 0;
                            OP_FORMAT: begin
                                profile <= operand[1:0];
                                lsb_first <= operand[4];
                                tx_from_fifo <= operand[5];
                                save_rx <= operand[6];
                                width_minus_one <= operand[9:7];
                                pins_enabled <= 1;
                                polarity <= preset_sync && operand[2];
                                leading_launch <= preset_sync && operand[3];
                                trailing_sample <= preset_open_drain || (preset_sync && operand[3]);
                                wait_clock <= preset_open_drain;
                                prefix_enable <= preset_async;
                                prefix_bit <= 0;
                                qualify_prefix <= preset_async && operand[6];
                                has_tail <= preset_async || operand[10];
                                tail_bit <= preset_async || operand[11];
                                check_tail <= (preset_open_drain && !operand[6]) ||
                                              (preset_async && operand[6]);
                                expected_tail <= preset_async;
                                negative_ack <= preset_open_drain;
                                clock_enable <= preset_sync || preset_open_drain;
                                clock_open_drain <= preset_open_drain;
                                data_enable <= !preset_raw && (!preset_async || operand[5]);
                                data_open_drain <= preset_open_drain;
                                select_enable <= preset_sync;
                                clock_pin <= 0;
                                data_pin <= preset_async ? 3'd0 : 3'd1;
                                sample_pin <= preset_sync ? 3'd2 : 3'd1;
                                if (!pins_enabled || operand[1:0] != profile) begin
                                    serial_clock <= preset_open_drain || (preset_sync && operand[2]);
                                    serial_data <= 1;
                                    auxiliary <= 1;
                                end
                            end
                            OP_FIRST: first_ticks <= operand;
                            OP_SECOND: second_ticks <= operand;
                            OP_PINS: begin
                                {auxiliary, serial_data, serial_clock} <= operand[2:0];
                                if (operand[3]) running <= 0;
                            end
                            OP_DELAY: begin
                                ticks <= operand;
                                state <= DELAY;
                            end
                            OP_WAITPIN: if (gpio_in[operand[2:0]] == operand[3])
                                pc <= pc + 1'b1;
                            else
                                pc <= pc;
                            OP_SHIFT, OP_SHIFTL: begin
                                words_left <= opcode == OP_SHIFT ? operand : 12'd0;
                                latched_source <= opcode == OP_SHIFTL;
                                latch_transform <= operand[2:0];
                                nack <= 0;
                                state <= WAIT_DATA;
                            end
                            OP_JUMP: pc <= operand[4:0];
                            OP_JNACK: if (nack) pc <= operand[4:0];
                            OP_LATCH: begin
                                if (tx_available)
                                    latched_byte <= tx_front;
                                else
                                    pc <= pc;
                            end
                            OP_PHASES: begin
                                polarity <= operand[0];
                                leading_launch <= operand[1];
                                trailing_sample <= operand[2];
                                wait_clock <= operand[3];
                                prefix_enable <= operand[4];
                                prefix_bit <= operand[5];
                                qualify_prefix <= operand[6];
                                check_tail <= operand[7];
                                expected_tail <= operand[8];
                                negative_ack <= operand[9];
                                data_open_drain <= operand[10];
                                select_enable <= operand[11];
                                serial_clock <= operand[0];
                            end
                            OP_ROUTE: begin
                                sample_pin <= operand[2:0];
                                clock_pin <= operand[5:3];
                                data_pin <= operand[8:6];
                                clock_enable <= operand[9];
                                clock_open_drain <= operand[10];
                                data_enable <= operand[11];
                            end
                            default: begin
                                errors[5] <= 1;
                                running <= 0;
                                pins_enabled <= 0;
                            end
                        endcase
                    end

                    WAIT_DATA: if (begin_word) begin
                        tx_shift <= word_data;
                        rx_shift <= 0;
                        cell_index <= 0;
                        ticks <= first_ticks;
                        if (!leading_launch)
                            serial_data <= first_bit;
                        if (qualified)
                            state <= WAIT_RX_START;
                        else
                            state <= FIRST;
                    end

                    WAIT_RX_START: if (sample_bit == prefix_bit) begin
                        ticks <= first_ticks;
                        state <= FIRST;
                    end

                    FIRST: if (!timer_done) begin
                        ticks <= ticks - 1'b1;
                    end else if (qualified && !trailing_sample &&
                                 prefix_cell && sample_bit != prefix_bit) begin
                        state <= WAIT_RX_START;
                    end else begin
                        if (sample_edge && payload_cell)
                            rx_shift <= sampled_rx;
                        serial_clock <= !polarity;
                        if (leading_launch)
                            serial_data <= current_bit;
                        ticks <= second_ticks;
                        if (wait_clock) begin
                            state <= WAIT_CLOCK;
                        end else begin
                            state <= SECOND;
                        end
                    end

                    WAIT_CLOCK: if (gpio_in[clock_pin] == !polarity)
                        state <= SECOND;

                    SECOND: if (!timer_done) begin
                        ticks <= ticks - 1'b1;
                    end else if (qualified && trailing_sample &&
                                 prefix_cell && sample_bit != prefix_bit) begin
                        serial_clock <= polarity;
                        state <= WAIT_RX_START;
                    end else begin
                        serial_clock <= polarity;
                        if (sample_edge && payload_cell)
                            rx_shift <= sampled_rx;
                        ticks <= first_ticks;
                        if (!word_done) begin
                            cell_index <= cell_index + 1'b1;
                            tx_shift <= advanced_tx;
                            if (!leading_launch)
                                serial_data <= next_bit;
                            state <= FIRST;
                        end else if (save_rx && !rx_room) begin
                            errors[1] <= 1;
                            state <= EXECUTE;
                        end else if (nack_now) begin
                            nack <= 1;
                            errors[2] <= 1;
                            state <= EXECUTE;
                        end else if (words_left == 0) begin
                            state <= EXECUTE;
                        end else if (need_tx && !tx_available) begin
                            errors[0] <= 1;
                            state <= EXECUTE;
                        end else begin
                            words_left <= words_left - 1'b1;
                            tx_shift <= word_data;
                            rx_shift <= 0;
                            cell_index <= 0;
                            if (!leading_launch)
                                serial_data <= first_bit;
                            state <= qualified ? WAIT_RX_START : FIRST;
                        end
                    end

                    DELAY: if (timer_done)
                        state <= EXECUTE;
                    else
                        ticks <= ticks - 1'b1;

                    default: state <= EXECUTE;
                endcase
            end
        end
    end
endmodule
