`default_nettype none

// A rule can capture a bit, emit a bit, or do both. The selected input
// edges and their meaning live in the resident rules.
module rule_serial (
    input  wire        clk, rst_n,
    input  wire        running, stop,
    input  wire        write_config, write_tx, read_rx,
    input  wire [31:0] host_wdata,
    input  wire [7:0]  gpio_in,
    input  wire [1:0]  operation,
    input  wire        timeout,
    input  wire        lookup_done,
    input  wire [15:0] lookup_data,
    output reg         lookup_mode,
    output wire        lookup_pending,
    output wire [6:0]  lookup_key,
    output reg         enabled,
    output reg         framed_rx,
    output reg         framed_tx,
    output wire        selected,
    output reg         tx_bit,
    output wire [31:0] config_data, fifo_status, rx_data
);
    reg [2:0] data_pin, qualify_pin;
    reg qualify_high, preload, lsb_first, selected_before, awaiting_stop;
    reg [2:0] bit_index;
    reg [3:0] tx_phase;
    reg [7:0] rx_shift;
    reg [7:0] seed, response;
    reg feedback, pair_valid;
    reg [15:0] response_pair;
    reg [7:0] tx_fifo [0:3];
    reg [7:0] rx_fifo [0:3];
    reg [1:0] tx_read, tx_write, rx_read, rx_write;
    reg [2:0] tx_count, rx_count;
    reg tx_overflow, tx_underrun, rx_overflow;

    assign selected = enabled && gpio_in[qualify_pin] == qualify_high;
    wire active = running && selected && !stop;
    wire sampled = gpio_in[data_pin];
    wire capture = active && !framed_tx && operation[0];
    wire emit = active && !framed_rx && !framed_tx && (operation[1] || (preload && !selected_before));
    wire last_capture = capture && bit_index == 7;
    wire check_stop = active && awaiting_stop && timeout;
    wire byte_received = framed_rx ? check_stop && sampled : last_capture && !lookup_mode;
    wire framed_step = active && framed_tx && timeout;
    wire stop_tx = framed_step && tx_phase == 9;
    wire tx_pop = !lookup_mode && tx_count != 0 && (stop_tx || (!framed_rx && last_capture));
    wire tx_push = write_tx && !lookup_mode && (tx_count != 4 || tx_pop) && !stop;
    wire rx_pop = read_rx && rx_count != 0 && !stop;
    wire rx_push = byte_received && (rx_count != 4 || rx_pop);
    wire [2:0] tx_index = lsb_first ? bit_index : ~bit_index;
    wire [2:0] frame_bit = tx_phase[2:0] - 3'd1;
    wire [2:0] frame_index = lsb_first ? frame_bit : ~frame_bit;
    wire [7:0] received = lsb_first ? {sampled, rx_shift[7:1]} : {rx_shift[6:0], sampled};

    // MSB-first lookup. After seven captures the prefix is in rx_shift[6:0].
    // The final input bit selects one of the two bytes from the same SRAM word.
    wire [7:0] context_byte = feedback ? response : 8'b0;
    assign lookup_key = rx_shift[6:0] ^ context_byte[7:1];
    assign lookup_pending = lookup_mode && active && bit_index == 7 && !pair_valid;
    wire [7:0] next_response = (sampled ^ context_byte[0]) ? response_pair[15:8] : response_pair[7:0];

    assign config_data = {8'b0, seed, 2'b0, feedback, lookup_mode,
                          framed_tx, framed_rx, lsb_first, preload, qualify_high,
                          qualify_pin, data_pin, enabled};
    assign fifo_status = {23'b0, rx_overflow, tx_underrun, tx_overflow, rx_count, tx_count};
    assign rx_data = rx_count != 0 ? {24'b0, rx_fifo[rx_read]} : 0;

    // Inactive select cancels partial commands, including an in-flight read.
    // Only pair_valid needs clearing. Uninitialized payloads are never selected.
    always @(posedge clk) begin
        if (lookup_pending && lookup_done)
            response_pair <= lookup_data;
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            seed <= 0;
            lookup_mode <= 0;
            feedback <= 0;
            pair_valid <= 0;
            response <= 0;
        end else begin
            if (write_config) begin
                lookup_mode <= host_wdata[12] && host_wdata[0] && host_wdata[11:9] == 0;
                feedback <= host_wdata[13];
                seed <= host_wdata[23:16];
            end
            if (!active || !lookup_mode) begin
                pair_valid <= 0;
                response <= seed;
            end else if (last_capture) begin
                pair_valid <= 0;
                response <= pair_valid ? next_response : 8'hff;
            end else if (lookup_pending && lookup_done) begin
                pair_valid <= 1;
            end
        end
    end

    always @(posedge clk) begin
        if (tx_push)
            tx_fifo[tx_write] <= host_wdata[7:0];
        if (rx_push)
            rx_fifo[rx_write] <= framed_rx ? rx_shift : received;
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            {framed_tx, framed_rx, lsb_first, preload, qualify_high, qualify_pin, data_pin, enabled} <= 0;
            selected_before <= 0;
            awaiting_stop <= 0;
            bit_index <= 0;
            tx_phase <= 0;
            rx_shift <= 0;
            tx_bit <= 1;
            tx_read <= 0;
            tx_write <= 0;
            rx_read <= 0;
            rx_write <= 0;
            tx_count <= 0;
            rx_count <= 0;
            tx_overflow <= 0;
            tx_underrun <= 0;
            rx_overflow <= 0;
        end else begin
            if (write_config)
                {framed_tx, framed_rx, lsb_first, preload, qualify_high, qualify_pin,
                 data_pin, enabled} <= host_wdata[11:0];
            selected_before <= active;
            if (!active) begin
                awaiting_stop <= 0;
                bit_index <= 0;
                tx_phase <= 0;
                rx_shift <= 0;
                tx_bit <= 1;
            end else begin
                // A framed receive commits the buffered byte only after a high stop sample.
                if (framed_rx && last_capture)
                    awaiting_stop <= 1;
                else if (check_stop)
                    awaiting_stop <= 0;
                if (capture) begin
                    bit_index <= bit_index + 1'b1;
                    rx_shift <= received;
                end
                if (emit)
                    tx_bit <= lookup_mode ? response[tx_index] :
                              tx_count == 0 ? 1'b1 : tx_fifo[tx_read][tx_index];
                if (framed_step) begin
                    // The loaded rule chooses the period between each of these symbols.
                    if (stop_tx) begin
                        tx_phase <= 0;
                        tx_bit <= 1;
                    end else if (tx_phase != 0) begin
                        tx_phase <= tx_phase + 1'b1;
                        tx_bit <= tx_fifo[tx_read][frame_index];
                    end else if (tx_count != 0) begin
                        tx_phase <= 1;
                        tx_bit <= 0;
                    end
                end
            end

            if (stop) begin
                tx_read <= 0;
                tx_write <= 0;
                rx_read <= 0;
                rx_write <= 0;
                tx_count <= 0;
                rx_count <= 0;
                tx_overflow <= 0;
                tx_underrun <= 0;
                rx_overflow <= 0;
            end else begin
                if (tx_push) tx_write <= tx_write + 1'b1;
                if (tx_pop) tx_read <= tx_read + 1'b1;
                if (rx_push) rx_write <= rx_write + 1'b1;
                if (rx_pop) rx_read <= rx_read + 1'b1;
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
                if (write_tx && !tx_push) tx_overflow <= 1;
                if (lookup_mode ? last_capture && !pair_valid :
                                  !framed_rx && capture && tx_count == 0)
                    tx_underrun <= 1;
                if (byte_received && !rx_push) rx_overflow <= 1;
            end
        end
    end
endmodule

`default_nettype wire
