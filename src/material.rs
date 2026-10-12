use gtk::{cairo, prelude::*};
use std::{cell::RefCell, f64::consts::PI, rc::Rc};
use vitrilyr::config::Config;

struct State {
    radius: f64,
    opacity: f64,
    reflection: f64,
    pointer: f64,
    target: f64,
    animate: bool,
}

pub struct Material {
    pub widget: gtk::DrawingArea,
    state: Rc<RefCell<State>>,
}

impl Material {
    pub fn new(root: &gtk::Overlay) -> Self {
        let widget = gtk::DrawingArea::new();
        widget.set_can_target(false);
        widget.set_hexpand(true);
        widget.set_vexpand(true);
        let state = Rc::new(RefCell::new(State {
            radius: 32.0,
            opacity: 0.3,
            reflection: 0.65,
            pointer: 0.3,
            target: 0.3,
            animate: true,
        }));
        let paint = state.clone();
        widget.set_draw_func(move |_, cr, width, height| {
            draw(cr, f64::from(width), f64::from(height), &paint.borrow());
        });
        let motion = gtk::EventControllerMotion::new();
        let state_motion = state.clone();
        let weak = root.downgrade();
        motion.connect_motion(move |_, x, _| {
            if let Some(root) = weak.upgrade() {
                state_motion.borrow_mut().target =
                    (x / f64::from(root.width().max(1))).clamp(0.0, 1.0);
            }
        });
        let state_leave = state.clone();
        motion.connect_leave(move |_| state_leave.borrow_mut().target = 0.3);
        root.add_controller(motion);
        Self { widget, state }
    }
    pub fn configure(&self, config: &Config, animations: bool) {
        self.widget
            .set_visible(config.liquid && config.theme == "glass");
        let mut state = self.state.borrow_mut();
        state.radius = f64::from(config.liquid_radius);
        state.opacity = config.opacity;
        state.reflection = config.reflections;
        state.animate = animations;
        self.widget.queue_draw();
    }
    pub fn tick(&self) {
        if !self.widget.is_visible() {
            return;
        }
        let mut state = self.state.borrow_mut();
        let delta = state.target - state.pointer;
        if delta.abs() > 0.001 {
            state.pointer += delta * if state.animate { 0.3 } else { 1.0 };
            self.widget.queue_draw();
        }
    }
}

fn rounded(cr: &cairo::Context, w: f64, h: f64, radius: f64, inset: f64) {
    let r = (radius - inset)
        .max(0.0)
        .min((w.min(h) / 2.0 - inset).max(0.0));
    cr.new_sub_path();
    cr.arc(w - inset - r, inset + r, r, -PI / 2.0, 0.0);
    cr.arc(w - inset - r, h - inset - r, r, 0.0, PI / 2.0);
    cr.arc(inset + r, h - inset - r, r, PI / 2.0, PI);
    cr.arc(inset + r, inset + r, r, PI, 3.0 * PI / 2.0);
    cr.close_path();
}

fn draw(cr: &cairo::Context, w: f64, h: f64, s: &State) {
    if w < 2.0 || h < 2.0 {
        return;
    }
    // Clear glass: the compositor supplies the (refracted) scene, this layer only adds
    // the light the eye uses to read a sheet of glass — a faint body, two specular
    // edges, a double inner rim and a soft caustic.
    let light = s.pointer;
    rounded(cr, w, h, s.radius, 0.5);
    cr.set_source_rgba(0.06, 0.065, 0.075, 0.02 + s.opacity * 0.10);
    let _ = cr.fill_preserve();
    let caustic = cairo::RadialGradient::new(
        w * light,
        -h * 0.35,
        0.0,
        w * light,
        -h * 0.35,
        h.max(w * 0.45),
    );
    caustic.add_color_stop_rgba(0.0, 1.0, 1.0, 1.0, 0.06 * s.reflection);
    caustic.add_color_stop_rgba(0.55, 1.0, 1.0, 1.0, 0.015 * s.reflection);
    caustic.add_color_stop_rgba(1.0, 1.0, 1.0, 1.0, 0.0);
    let _ = cr.set_source(&caustic);
    let _ = cr.fill();

    // Key light from the upper left, back light from the lower right; both slide with
    // the pointer so the edge glints like a moving reflection.
    let key = cairo::LinearGradient::new(w * (light - 0.3), 0.0, w * (light + 0.45), h);
    key.add_color_stop_rgba(0.0, 1.0, 1.0, 1.0, 0.55 + s.reflection * 0.4);
    key.add_color_stop_rgba(0.22, 1.0, 1.0, 1.0, 0.16 + s.reflection * 0.1);
    key.add_color_stop_rgba(0.5, 1.0, 1.0, 1.0, 0.04);
    key.add_color_stop_rgba(1.0, 1.0, 1.0, 1.0, 0.0);
    rounded(cr, w, h, s.radius, 0.75);
    let _ = cr.set_source(&key);
    cr.set_line_width(1.25);
    let _ = cr.stroke();
    let back = cairo::LinearGradient::new(w * (light + 0.3), h, w * (light - 0.45), 0.0);
    back.add_color_stop_rgba(0.0, 1.0, 1.0, 1.0, 0.18 + s.reflection * 0.35);
    back.add_color_stop_rgba(0.25, 1.0, 1.0, 1.0, 0.05);
    back.add_color_stop_rgba(1.0, 1.0, 1.0, 1.0, 0.0);
    rounded(cr, w, h, s.radius, 0.75);
    let _ = cr.set_source(&back);
    cr.set_line_width(1.25);
    let _ = cr.stroke();

    // Double edge: a bright inner line and a darker one that gives the slab thickness.
    rounded(cr, w, h, s.radius, 2.0);
    cr.set_source_rgba(1.0, 1.0, 1.0, 0.10 * s.reflection.max(0.3));
    cr.set_line_width(1.0);
    let _ = cr.stroke();
    rounded(cr, w, h, s.radius, 3.5);
    cr.set_source_rgba(0.0, 0.0, 0.0, 0.06);
    cr.set_line_width(1.0);
    let _ = cr.stroke();
}
