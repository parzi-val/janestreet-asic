`default_nettype none

module ethernet_host (
    input  wire        clk, rst_n,
    input  wire        wr, rd,
    input  wire [7:0]  addr,
    input  wire [31:0] data,
    output reg  [31:0] result,
    output wire        running,
    input  wire        rx_p, rx_n,
    output wire        tx_p, tx_n,
    output wire        mem_wr, mem_rd,
    output wire [7:0]  mem_addr,
    output wire [15:0] mem_data,
    input  wire [15:0] mem_q
);
    localparam [1:0] IDLE = 0, RECEIVE = 1, TRANSMIT = 2, RECEIVED = 3;
    reg [1:0] state;
    reg [8:0] loaded_words, read_word;
    reg [9:0] rx_length, tx_length, tx_position;
    reg failed, rx_overflow, rx_prefetch;
    reg [7:0] rx_low;
    reg tx_fetch, tx_valid;
    reg [15:0] tx_word;

    wire receive = state == RECEIVE;
    wire transmit = state == TRANSMIT;
    wire received = state == RECEIVED;
    assign running = state != IDLE;
    wire command = wr && addr == 8'h40;
    wire relinquish = wr && addr == 8'h38 && data[2:0] != 4 && !running;
    wire start_tx = command && data[1:0] == 2;
    wire [9:0] requested = data[25:16];
    wire [9:0] loaded_bytes = {loaded_words, 1'b0};

    wire tx_ready, tx_busy, tx_error;
    wire tx_more = tx_position < tx_length;
    wire [9:0] tx_next = tx_position + 1'b1;
    wire tx_last = tx_next == tx_length;
    wire tx_send = transmit && tx_valid && tx_more;
    ethernet_tx sender (
        .clk(clk), .rst(!rst_n || !transmit),
        .tx_data(tx_position[0] ? tx_word[15:8] : tx_word[7:0]),
        .tx_valid(tx_send), .tx_last(tx_last), .tx_ready(tx_ready),
        .tx_error(tx_error), .tx_p(tx_p), .tx_n(tx_n), .tx_busy(tx_busy)
    );

    wire [7:0] rx_byte;
    wire rx_valid, rx_good, rx_error;
    ethernet_rx receiver (
        .clk(clk), .rst(!rst_n || !receive), .rx_p(rx_p), .rx_n(rx_n),
        .rx_data(rx_byte), .rx_valid(rx_valid), .rx_good(rx_good), .rx_error(rx_error)
    );

    wire write_host = wr && addr == 8'h43 && !running && loaded_words < 256;
    wire write_rx_pair = receive && rx_valid && rx_length < 512 && rx_length[0];
    wire commit_rx = receive && rx_good && !rx_overflow;
    wire write_rx_tail = commit_rx && rx_length[0];
    wire read_tx = transmit && tx_more && !tx_fetch && !tx_valid;
    wire [9:0] rx_words = (rx_length + 1'b1) >> 1;
    wire pop_rx = rd && addr == 8'h43 && received && read_word < rx_words;
    wire [8:0] next_read_word = read_word + {8'b0, pop_rx};
    wire read_rx = received && (rx_prefetch || (pop_rx && next_read_word < rx_words));

    assign mem_wr = write_host || write_rx_pair || write_rx_tail;
    assign mem_rd = read_tx || read_rx;
    assign mem_addr = write_host ? loaded_words[7:0] :
                      receive ? rx_length[8:1] :
                      transmit ? tx_position[8:1] : next_read_word[7:0];
    assign mem_data = write_host ? data[15:0] :
                      {write_rx_tail ? 8'h00 : rx_byte, rx_low};

    always @* begin
        case (addr)
            8'h41: result = {28'b0, failed, received, transmit, running};
            8'h42: result = received ? {22'b0, rx_length} : 32'b0;
            8'h43: result = received && read_word < rx_words ? {16'b0, mem_q} : 32'b0;
            default: result = 0;
        endcase
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= IDLE;
            loaded_words <= 0;
            read_word <= 0;
            rx_length <= 0;
            tx_length <= 0;
            tx_position <= 0;
            failed <= 0;
            rx_overflow <= 0;
            rx_prefetch <= 0;
            rx_low <= 0;
            tx_fetch <= 0;
            tx_valid <= 0;
            tx_word <= 0;
        end else if (relinquish || (command && data[1:0] == 3)) begin
            state <= IDLE;
            loaded_words <= 0;
            failed <= 0;
            tx_fetch <= 0;
            tx_valid <= 0;
        end else begin
            case (state)
                IDLE: begin
                    if (write_host) loaded_words <= loaded_words + 1'b1;
                    if (start_tx) begin
                        if (requested != 0 && requested <= loaded_bytes) begin
                            state <= TRANSMIT;
                            failed <= 0;
                            tx_length <= requested;
                            tx_position <= 0;
                            loaded_words <= 0;
                        end else begin
                            failed <= 1;
                        end
                    end else if (command && data[1:0] == 1) begin
                        state <= RECEIVE;
                        failed <= 0;
                        loaded_words <= 0;
                        rx_length <= 0;
                        rx_overflow <= 0;
                    end
                end
                RECEIVE: begin
                    if (rx_valid) begin
                        if (rx_length == 512)
                            rx_overflow <= 1;
                        else begin
                            rx_length <= rx_length + 1'b1;
                            if (!rx_length[0]) rx_low <= rx_byte;
                        end
                    end
                    if (commit_rx) begin
                        state <= RECEIVED;
                        read_word <= 0;
                        rx_prefetch <= 1;
                    end else if (rx_error || rx_good) begin
                        failed <= 1;
                        rx_length <= 0;
                        rx_overflow <= 0;
                    end
                end
                TRANSMIT: begin
                    tx_fetch <= read_tx;
                    if (tx_fetch) begin
                        tx_word <= mem_q;
                        tx_valid <= 1;
                    end
                    if (tx_send && tx_ready) begin
                        tx_position <= tx_next;
                        if (tx_position[0] || tx_last) tx_valid <= 0;
                    end
                    if (tx_error || (!tx_more && !tx_busy)) begin
                        state <= IDLE;
                        failed <= tx_error;
                    end
                end
                RECEIVED: begin
                    rx_prefetch <= 0;
                    if (pop_rx) read_word <= next_read_word;
                end
            endcase
        end
    end
endmodule

`default_nettype wire
