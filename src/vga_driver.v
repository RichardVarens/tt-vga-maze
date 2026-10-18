/*
 * Maze, built one piece at a time.
 *
 * PIECES so far:
 *   1 - the cell decode     (pixel -> cell, just a bit slice)
 *   2 - the maze walls       (rooms joined in a tree, walls elsewhere)
 *   3 - the player and goal  (two cells, drawn as markers over the floor)
 *   4 - the buttons          (edge-detect a press, step into floor only)
 *   5 - reaching the goal    (flash, then start the next level)
 *   6 - a maze generator     (a fresh, always-solvable maze every level)
 *   7 - a testbench          (proves every maze is solvable - see tb/)
 *
 * The screen is split into cells of 32 by 32 pixels, so the grid is 20 across
 * and 15 down. "Which cell is this pixel in?" is just a shift: take the top
 * bits of pix_x and pix_y. No divider, no multiplier, no memory.
 *
 * The maze is a traditional one, GENERATED from the level number. Rooms sit at
 * the odd cells; each joins its neighbour north or east by a pseudo-random
 * choice from the level. Those choices form a spanning tree, so every room is
 * reachable - always solvable - and the maze has real dead ends and junctions.
 * Walls fill every other cell. Nothing is stored.
 *
 * The player moves with the four direction buttons on ui_in[3:0]. One press is
 * one step; a move into a wall is refused. ui_in[4] jumps to a fresh maze.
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

    localparam integer CX_BITS = 10 - CELL_LOG2;   // slice width: 0..COLS-1
    localparam integer CY_BITS = 10 - CELL_LOG2;   // slice width: 0..ROWS-1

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
    // PLAYER AND GOAL   Two single cells, remembered as coordinates.
    //
    //   START is where the player begins and GOAL is the cell to reach. Both
    //   must be OPEN cells in the maze below (a 0 bit), or the player would be
    //   standing in a wall and the goal would be buried. They are NOT special
    //   in the bitmap - the maze only knows wall and floor. The two markers are
    //   drawn on top of the floor in the DRAWING section.
    //
    //   The player lives in CELL coordinates, not pixels, so that "the cell the
    //   player is in" is available directly for the move check in piece 4.
    // ========================================================================

    localparam [CX_BITS-1:0] START_X = 1;    // top-left room
    localparam [CY_BITS-1:0] START_Y = 1;
    localparam [CX_BITS-1:0] GOAL_X  = 17;   // bottom-right room
    localparam [CY_BITS-1:0] GOAL_Y  = 13;

    reg [CX_BITS-1:0] player_x;
    reg [CY_BITS-1:0] player_y;

    reg [7:0] level;   // the maze is generated from this, so it lives here

    wire is_player_cell = (cell_x == player_x) && (cell_y == player_y);
    wire is_goal_cell   = (cell_x == GOAL_X)   && (cell_y == GOAL_Y);
    wire win            = is_player_cell && is_goal_cell;   // standing on the goal

    // Sub-cell windows for the two markers, in pixels from the cell's top left.
    // A black margin on each side keeps them from touching the cell edge. The
    // numbers assume the 32 px cell (CELL_LOG2 = 5).
    localparam [CELL_LOG2-1:0] PLAYER_LO = 8;    // 8..24 -> a 16 px square
    localparam [CELL_LOG2-1:0] PLAYER_HI = 24;
    localparam [CELL_LOG2-1:0] GOAL_LO   = 10;   // 10..22 -> a 12 px square
    localparam [CELL_LOG2-1:0] GOAL_HI   = 22;

    // ========================================================================
    // MAZE GENERATOR   A traditional maze: rooms joined by a spanning tree.
    //
    //   Rooms sit at the odd cells (both x and y odd); every other cell is a
    //   wall. Each room joins its neighbour NORTH or EAST by a pseudo-random
    //   choice that depends on the level. Because every room makes exactly one
    //   such choice, the passages form a SPANNING TREE - every room is reachable
    //   from every other, so the maze is always solvable, and it has real dead
    //   ends and junctions. Walls fill every other cell.
    //
    //   Top-row rooms must go east and right-column rooms must go north (there
    //   is nothing above / beside them), which is what closes the tree.
    //
    //   Costs no memory: the wall bit for a cell is worked out on the fly from
    //   (cell_x, cell_y, level). Storing mazes would need 300 bits a level.
    // ========================================================================

    localparam [CY_BITS-1:0] LAST_ROW   = ROWS - 1;
    localparam [CX_BITS-1:0] LAST_COL   = COLS - 1;
    localparam [CY_BITS-1:0] TOP_ROW    = 1;          // top row of rooms
    localparam [CX_BITS-1:0] RIGHT_ROOM = COLS - 3;   // rightmost room column

    // Does room (rx, ry) join EAST (else north)? The top row can only go east
    // and the right column only north; in between, a small hash of the level
    // and the room's position picks. Change the constants to redraw the maze.
    function prefer_east;
        input [CX_BITS-1:0] rx;   // room column (odd)
        input [CY_BITS-1:0] ry;   // room row (odd)
        reg [7:0] h;
        begin
            if      (ry == TOP_ROW)    prefer_east = 1'b1;   // only way out
            else if (rx == RIGHT_ROOM) prefer_east = 1'b0;   // only way out
            else begin
                h = ({3'b000, rx} * 8'd17) ^ ({3'b000, ry} * 8'd31) ^ level;
                h = h ^ (h >> 3);
                prefer_east = h[2] ^ h[5];
            end
        end
    endfunction

    // Is cell (cx, cy) a wall? Border solid; a room is open; everything else is
    // wall EXCEPT the passage between a room and the neighbour it joined. This
    // is the whole maze, called for the pixel drawn and the cell moved into.
    function wall_at;
        input [CX_BITS-1:0] cx;
        input [CY_BITS-1:0] cy;
        reg prefer;
        begin
            if      (cy == {CY_BITS{1'b0}} || cy == LAST_ROW ||
                     cx == {CX_BITS{1'b0}} || cx == LAST_COL)
                wall_at = 1'b1;                        // outer border
            else if (cx[0] && cy[0])
                wall_at = 1'b0;                        // room: floor
            else if (!cx[0] && !cy[0])
                wall_at = 1'b1;                        // pillar: always wall
            else if (!cx[0] && cy[0]) begin            // opening east of room (cx-1, cy)
                prefer  = prefer_east(cx - 1'b1, cy);
                wall_at = !(prefer && (cx != RIGHT_ROOM + 1'b1));
            end else begin                             // opening north of room (cx, cy+1)
                prefer  = prefer_east(cx, cy + 1'b1);
                wall_at = !(!prefer && (cy + 1'b1 != TOP_ROW));
            end
        end
    endfunction

    wire wall = wall_at(cell_x, cell_y);   // the cell being drawn now

    // ========================================================================
    // BUTTONS   ui_in[3:0] are the four direction buttons, one per direction:
    //   bit 0 left, bit 1 right, bit 2 up, bit 3 down - matching the viewer's
    //   pinout (ui[0] = steer left, ui[1] = steer right). ui_in[4] is the
    //   new-maze button. A real button is not synchronised to clk, so it passes
    //   through two registers first; a rising edge after that means "a fresh
    //   press", and one press is worth one step.
    // ========================================================================

    localparam integer BTN_LEFT  = 0;   // ui_in[0]
    localparam integer BTN_RIGHT = 1;   // ui_in[1]
    localparam integer BTN_UP    = 2;   // ui_in[2]
    localparam integer BTN_DOWN  = 3;   // ui_in[3]
    localparam integer BTN_NEW   = 4;   // ui_in[4]: jump to a fresh maze

    wire [4:0] btn = ui_in[4:0];

    reg [4:0] btn_meta;
    reg [4:0] btn_sync;
    reg [4:0] btn_prev;

    always @(posedge clk) begin
        btn_meta <= btn;
        btn_sync <= btn_meta;
        btn_prev <= btn_sync;
    end

    wire [4:0] btn_press = btn_sync & ~btn_prev;   // one pulse per press

    wire go_right  = btn_press[BTN_RIGHT];
    wire go_left   = btn_press[BTN_LEFT];
    wire go_up     = btn_press[BTN_UP];
    wire go_down   = btn_press[BTN_DOWN];
    wire new_maze  = btn_press[BTN_NEW];
    wire any_press = |btn_press[3:0];   // movement only; new-maze is separate

    // ========================================================================
    // MOVE CHECK   Work out the cell the player WOULD move to, ask the generator
    //   about that ONE cell, and step only if it is floor. That single test is
    //   the whole collision rule - no four-way neighbour test, no arithmetic.
    //   Direction shares a priority (right, left, up, down) for the odd case of
    //   two buttons pressed in the same cycle.
    // ========================================================================

    reg [CX_BITS-1:0] dest_x;
    reg [CY_BITS-1:0] dest_y;

    always @(*) begin
        dest_x = player_x;
        dest_y = player_y;
        if      (go_right) dest_x = player_x + 1'b1;
        else if (go_left)  dest_x = player_x - 1'b1;
        else if (go_up)    dest_y = player_y - 1'b1;
        else if (go_down)  dest_y = player_y + 1'b1;
    end

    wire dest_wall = wall_at(dest_x, dest_y);   // one test, straight from the generator

    // Step only into floor. The maze border is solid wall, so it doubles as the
    // "stay on the board" check: a step into column 0/19 or row 0/14 hits a
    // wall bit and is refused.
    //
    // Reaching the goal STOPS the level: the player freezes, the screen flashes,
    // and after a short hold the next level begins (the counter goes up and the
    // player returns to the start). ui_in[4] jumps to a fresh maze immediately.
    localparam [24:0] WON_HOLD = 25'd25_000_000;   // ~1 s at 25 MHz

    reg        won;        // level complete, holding
    reg [24:0] won_cnt;    // counts the hold

    always @(posedge clk) begin
        if (!rst_n) begin
            player_x <= START_X;
            player_y <= START_Y;
            won      <= 1'b0;
            won_cnt  <= 25'd0;
            level    <= 8'd0;
        end else if (new_maze) begin
            level    <= level + 8'd1;      // manual: jump straight to a fresh maze
            player_x <= START_X;
            player_y <= START_Y;
            won      <= 1'b0;
            won_cnt  <= 25'd0;
        end else if (won) begin
            if (won_cnt == WON_HOLD) begin
                won      <= 1'b0;
                won_cnt  <= 25'd0;
                level    <= level + 8'd1;
                player_x <= START_X;
                player_y <= START_Y;
            end else begin
                won_cnt <= won_cnt + 25'd1;
            end
        end else if (win) begin
            won     <= 1'b1;
            won_cnt <= 25'd0;
        end else if (any_press && !dest_wall) begin
            player_x <= dest_x;
            player_y <= dest_y;
        end
    end

    // ========================================================================
    // WIN FLASH   While the level is won (see the state machine above) the whole
    //   screen blinks. The flash is just a free-running counter whose top bit
    //   toggles a few times a second - no timer module needed.
    // ========================================================================

    reg [23:0] flash_cnt;
    always @(posedge clk) begin
        if (!rst_n) flash_cnt <= 24'd0;
        else        flash_cnt <= flash_cnt + 1'b1;
    end

    wire flash_on = flash_cnt[22];   // toggles ~3 times a second at 25 MHz

    // ========================================================================
    // DRAWING   Priority, top to bottom: win flash, player, goal, wall, floor.
    //   First match wins, so the flash covers everything, the player sits over
    //   the goal, and both sit over the walls.
    // ========================================================================

    wire in_player_blob = (lx >= PLAYER_LO) && (lx < PLAYER_HI) &&
                          (ly >= PLAYER_LO) && (ly < PLAYER_HI);
    wire in_goal_blob   = (lx >= GOAL_LO)   && (lx < GOAL_HI)   &&
                          (ly >= GOAL_LO)   && (ly < GOAL_HI);

    reg [5:0] colour;

    always @(*) begin
        if      (!video_active)                    colour = 6'b000000;  // blanking
        else if (won && flash_on)                  colour = 6'b111111;  // WIN flash
        else if (is_player_cell && in_player_blob) colour = 6'b111111;  // white player
        else if (is_goal_cell   && in_goal_blob)   colour = 6'b001100;  // green goal
        else if (wall)                             colour = 6'b000011;  // blue wall
        else                                       colour = 6'b000000;  // black floor
    end

    // ---- to the pins, in the order the TinyVGA adapter expects. Leave as is.
    wire [1:0] R = colour[5:4];
    wire [1:0] G = colour[3:2];
    wire [1:0] B = colour[1:0];

    assign uo_out  = {hsync, B[0], G[0], R[0], vsync, B[1], G[1], R[1]};
    assign uio_out = 8'h00;
    assign uio_oe  = 8'h00;

    wire _unused_ok = &{ena, uio_in, ui_in, cell_id, lx, ly, level};

endmodule
