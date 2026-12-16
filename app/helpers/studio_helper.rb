module StudioHelper
  # Decorative strokes in a 24 × 24 viewBox. The surrounding text names each action.
  STUDIO_PATHS = {
    book: "M2 4Q7 3 12 6Q17 3 22 4V20Q17 19 12 22Q7 19 2 20ZM12 6V22M4 17Q8 17 12 20Q16 17 20 17",
    user: "M22 12A10 10 0 1 1 2 12A10 10 0 1 1 22 12Z" \
          "M15.2 9A3.2 3.2 0 1 1 8.8 9A3.2 3.2 0 1 1 15.2 9ZM5.5 19.5C6 12 18 12 18.5 19.5",
    mail: "M4 4H20Q22 4 22 6V18Q22 20 20 20H4Q2 20 2 18V6Q2 4 4 4ZM3 6L12 13L21 6",
    lock: "M5 10H19V21H5ZM8 10V7A4 4 0 0 1 16 7V10",
    chevron_right: "M9 5L16 12L9 19",
    arrow_left: "M4 12H21M11 5L4 12L11 19",
    message: "M6 18Q2 15 2 11C2 0 22 0 22 11Q22 20 10 19L4 22Z",
    send: "M2 10L22 2L14 22L10 14ZM10 14L22 2",
    search: "M17 10A7 7 0 1 1 3 10A7 7 0 1 1 17 10ZM15 15L21.5 21.5",
    shield: "M12 2Q16 5 21 5V11Q21 17 12 22Q3 17 3 11V5Q8 5 12 2ZM8 11L11 14L16 9",
    clipboard_check: "M8 5H4V22H20V5H16M8 2H16V7H8ZM8 14L11 17L16 11",
    users: "M12 8A4 4 0 1 1 4 8A4 4 0 1 1 12 8ZM2 20C2 12 14 12 14 20M16 5A3.5 3.5 0 0 1 16 12M16 15Q22 15 22 20",
    camera: "M3 7H7L9 4H15L17 7H21Q22 7 22 9V18Q22 20 20 20H4Q2 20 2 18V9Q2 7 3 7Z" \
            "M16 13A4 4 0 1 1 8 13A4 4 0 1 1 16 13Z",
    note: "M14 3H3V21H21V12M10 11L19 2L22 5L13 14L9 15Z",
    save: "M3 3H17L21 7V21H3ZM7 3V9H16V3M7 21V14H17V21",
    book_check: "M2 4Q7 2 12 6Q17 2 22 4V19Q17 17 12 21Q7 17 2 19ZM8 12L11 15L17 9",
    sparkles: "M14 2Q14 10 22 10Q14 10 14 18Q14 10 6 10Q14 10 14 2ZM6 14Q6 18 10 18Q6 18 6 22Q6 18 2 18Q6 18 6 14Z",
    plus_circle: "M22 12A10 10 0 1 1 2 12A10 10 0 1 1 22 12ZM7 12H17M12 7V17",
    pencil: "M3 16L17 2L22 7L8 21L2 22ZM14 5L19 10"
  }.freeze
  private_constant :STUDIO_PATHS

  def studio_icon(name)
    tag.svg(class: "studio-icon icon-#{name}", viewBox: "0 0 24 24", aria: { hidden: true }, focusable: "false") do
      tag.path(d: STUDIO_PATHS.fetch(name))
    end
  end
end
