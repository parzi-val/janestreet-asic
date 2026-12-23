`default_nettype none

// Configure while disabled, with at least two clocks per symbol and a
// nonzero, ordered delimiter range. Protocol parsing consumes the strobes.
module edge_sampler (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       enabled,
    input  wire       align_transitions,
    input  wire [1:0] pins,
    input  wire       idle_positive,
    input  wire [7:0] symbol_clocks,
    input  wire [7:0] delimiter_min,
    input  wire [7:0] delimiter_max,
    output reg  [1:0] symbol,
    output reg        symbol_valid,
    output reg        frame_end,
    output reg        frame_error,
    output reg  [7:0] delimiter_clocks
);
    localparam [1:0] WAIT_IDLE = 2'd0, ARMED = 2'd1,
                     SAMPLE = 2'd2, DELIMITER = 2'd3;

    (* async_reg = "true" *) reg [1:0] pin_meta, pin_sync;
    reg [1:0] previous_pins, state;
    reg [7:0] clocks_left;
    reg [8:0] delimiter_ticks;

    wire [1:0] idle = {!idle_positive, idle_positive};
    wire pins_changed = previous_pins != pin_sync;
    wire sampled_idle = pin_sync == idle;
    wire [7:0] half_reload = (symbol_clocks >> 1) - 1'b1;

    always @(posedge clk) begin
        pin_meta <= pins;
        pin_sync <= pin_meta;
    end

    always @(posedge clk) begin
        symbol_valid <= 0;
        frame_end <= 0;
        frame_error <= 0;
        previous_pins <= pin_sync;
        if (!rst_n || !enabled) begin
            state <= WAIT_IDLE;
            symbol <= 0;
            clocks_left <= 0;
            delimiter_ticks <= 0;
            delimiter_clocks <= 0;
        end else begin
            case (state)
                WAIT_IDLE: if (sampled_idle)
                    state <= ARMED;
                ARMED: if (pin_sync == ~idle) begin
                    clocks_left <= half_reload;
                    state <= SAMPLE;
                end else if (!sampled_idle) begin
                    state <= WAIT_IDLE;
                end
                SAMPLE: if (pin_sync == 2'b00) begin
                    delimiter_ticks <= 1;
                    state <= DELIMITER;
                end else if (pin_sync == 2'b11) begin
                    frame_error <= 1;
                    state <= WAIT_IDLE;
                end else if (align_transitions && pins_changed) begin
                    clocks_left <= half_reload;
                end else if (clocks_left == 0) begin
                    symbol <= pin_sync;
                    symbol_valid <= 1;
                    clocks_left <= symbol_clocks - 1'b1;
                end else begin
                    clocks_left <= clocks_left - 1'b1;
                end
                DELIMITER: if (pin_sync != 2'b00) begin
                    delimiter_clocks <= delimiter_ticks[8] ? 8'hff : delimiter_ticks[7:0];
                    if (sampled_idle && delimiter_ticks >= delimiter_min && delimiter_ticks <= delimiter_max)
                        frame_end <= 1;
                    else
                        frame_error <= 1;
                    state <= sampled_idle ? ARMED : WAIT_IDLE;
                end else if (!delimiter_ticks[8]) begin
                    delimiter_ticks <= delimiter_ticks + 1'b1;
                end
                default: state <= WAIT_IDLE;
            endcase
        end
    end
endmodule

`default_nettype wire
