`default_nettype none

// A FIFO gives firmware time to consume symbol and delimiter events. It
// discards the remainder of a frame if software falls behind.
module edge_rx_port (
    input  wire        clk, rst_n,
    input  wire        running,
    input  wire [7:0]  gpio_in, gpio_oe,
    input  wire        write_control, write_timing,
    input  wire [31:0] host_wdata,
    output wire [31:0] control_data, timing_data,
    input  wire        take,
    output wire        ready,
    output wire [2:0]  event_data
);
    reg [10:0] control;
    reg [23:0] timing;
    wire [2:0] low_pin = control[6:4];
    wire [2:0] high_pin = control[10:8];
    wire enabled = rst_n && running && control[0] && !gpio_oe[low_pin] && !gpio_oe[high_pin];
    wire [1:0] sample;
    wire symbol_valid, frame_end, frame_error;

    assign control_data = {21'd0, control};
    assign timing_data = {8'd0, timing};

    // Keep the new registers off the shared asynchronous reset-release tree.
    always @(posedge clk) begin
        if (!rst_n) begin
            control <= 0;
            timing <= 0;
        end else if (!running) begin
            if (write_control) control <= host_wdata[10:0];
            if (write_timing) timing <= host_wdata[23:0];
        end
    end

    edge_sampler sampler (
        .clk(clk), .rst_n(rst_n), .enabled(enabled), .align_transitions(control[1]),
        .pins({gpio_in[high_pin], gpio_in[low_pin]}), .idle_positive(control[2]),
        .symbol_clocks(timing[7:0]), .delimiter_min(timing[15:8]), .delimiter_max(timing[23:16]),
        .symbol(sample), .symbol_valid(symbol_valid), .frame_end(frame_end), .frame_error(frame_error),
        .delimiter_clocks()
    );

    localparam [2:0] END_EVENT = 3'd4, ERROR_EVENT = 3'd5;
    reg [2:0] queue [0:3];
    reg [1:0] head, tail;
    reg [2:0] used;
    reg dropping, pending_error;
    wire terminal = frame_end || frame_error;
    wire incoming = (symbol_valid || terminal) && !dropping;
    wire pop = take && !pending_error && used != 0;
    wire overflow = incoming && used == 4 && !pop;
    wire push = incoming && !overflow;

    assign ready = enabled && (pending_error || used != 0);
    assign event_data = pending_error ? ERROR_EVENT : queue[head];

    always @(posedge clk) begin
        if (rst_n && enabled && push)
            queue[tail] <= frame_error ? ERROR_EVENT : frame_end ? END_EVENT : {1'b0, sample};
    end

    always @(posedge clk) begin
        if (!enabled) begin
            head <= 0;
            tail <= 0;
            used <= 0;
            dropping <= 0;
            pending_error <= 0;
        end else if (overflow) begin
            head <= 0;
            tail <= 0;
            used <= 0;
            dropping <= !terminal;
            pending_error <= 1;
        end else begin
            if (take) pending_error <= 0;
            if (terminal) dropping <= 0;
            if (pop) head <= head + 1'b1;
            if (push) tail <= tail + 1'b1;
            case ({push, pop})
                2'b01: used <= used - 1'b1;
                2'b10: used <= used + 1'b1;
                default: begin end
            endcase
        end
    end
endmodule

`default_nettype wire
