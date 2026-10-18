/*
 * Maze, built one piece at a time.
 *
 * PIECE 1 - the cell decode, and a test pattern to prove it lines up.
 *
 * The screen is split into cells of 32 by 32 pixels, so the grid is 20 across
 * and 15 down. "Which cell is this pixel in?" is just a shift: take the top
 * bits of pix_x and pix_y. No divider, no multiplier, no memory - that is the
 * whole trick that makes a grid game cheap.
 *
 * Right now there is no maze and no player. The picture is only a checkerboard
 * so that you can SEE whether the cells line up. If the squares lock to the
 * grid with no drift and no strip at the edge, the decode is right and every
 * later piece stands on solid ground.
 *
 * Run it with Inspect > VGA output.
 */

`default_nettype none

module tt_um_richardvarens_maze (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input  wire       ena,
    input  wire       clk,
    input  wire       rst_n
);

    // ========================================================================
    // WIRING   The pins and the monitor's timing. Leave this as it is.
    // ========================================================================

    localparam integer CELL_LOG2 = 5;          // 2^5 = 32 pixels per cell
    localparam integer COLS      = 640 >> CELL_LOG2;   // 20 cells across
    localparam integer ROWS      = 480 >> CELL_LOG2;   // 15 cells down

    localparam integer CX_BITS = 5;            // enough bits for 0..COLS-1
    localparam integer CY_BITS = 5;            // enough bits for 0..ROWS-1

    wire       hsync;
    wire       vsync;
    wire       video_active;
    wire [9:0] pix_x;          // the pixel being drawn now: 0 to 639 across
    wire [9:0] pix_y;          // and 0 to 479 down

    hvsync_generator hvsync_gen (
        .clk(clk),
        .reset(~rst_n),
        .hsync(hsync),
        .vsync(vsync),
        .display_on(video_active),
        .hpos(pix_x),
        .vpos(pix_y)
    );

    // ========================================================================
    // CELL DECODE   Which cell is this pixel in?
    //   cell_x = pix_x / 32   (take the top bits)
    //   cell_y = pix_y / 32
    //   cell_id = {cell_y, cell_x}  the cell's number, 0 to 299
    //
    // lx and ly are where the pixel sits INSIDE its cell, 0 to 31. You will
    // need those later to draw the player smaller than its cell.
    // ========================================================================

    wire [CX_BITS-1:0] cell_x = pix_x[9:CELL_LOG2];
    wire [CY_BITS-1:0] cell_y = pix_y[9:CELL_LOG2];
    wire [CX_BITS+CY_BITS-1:0] cell_id = {cell_y, cell_x};

    wire [CELL_LOG2-1:0] lx = pix_x[CELL_LOG2-1:0];
    wire [CELL_LOG2-1:0] ly = pix_y[CELL_LOG2-1:0];

    // ========================================================================
    // TEST PATTERN   A checkerboard, one square per cell.
    //   Swap in anything that changes obviously from cell to cell while you are
    //   only checking the decode. Delete it in piece 2.
    // ========================================================================

    reg [5:0] colour;

    always @(*) begin
        if (!video_active)                 colour = 6'b000000;   // blanking
        else if (cell_x[0] ^ cell_y[0])    colour = 6'b110000;   // red
        else                               colour = 6'b001100;   // green
    end

    // ---- to the pins, in the order the TinyVGA adapter expects. Leave as is.
    wire [1:0] R = colour[5:4];
    wire [1:0] G = colour[3:2];
    wire [1:0] B = colour[1:0];

    assign uo_out  = {hsync, B[0], G[0], R[0], vsync, B[1], G[1], R[1]};
    assign uio_out = 8'h00;
    assign uio_oe  = 8'h00;

    wire _unused_ok = &{ena, uio_in, ui_in, cell_id, lx, ly};

endmodule
