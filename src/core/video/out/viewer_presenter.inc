/* Included by vo_gpu_next.c after struct priv. All GPU objects are owned by
 * the VO thread. A scene is drawn into an owned texture, never directly into
 * the visible swapchain. Retire CPU resources only after pl_tex_poll confirms
 * that the complete output texture is no longer used by the GPU.
 * The Win32 owner validates and commits these complete outputs to DComp. */
static void viewer_collect(struct priv *p, bool drain)
{
    for (int i=0; i<3; i++) {
        struct viewer_output *s=&p->viewer_output[i];
        if (s->scene && (drain || !pl_tex_poll(p->gpu,s->texture,0))) {
            viewer_scene_retire(s->scene);
            s->scene=NULL;
        }
    }
}

static int viewer_free_output(struct priv *p, pl_tex target)
{
    viewer_collect(p,false);
    for (int i=0;i<3;i++) {
        if (i==p->viewer_committed || i==p->viewer_pending) continue;
        struct viewer_output *s=&p->viewer_output[i];
        if (s->scene || (s->texture && pl_tex_poll(p->gpu,s->texture,0))) continue;
        struct pl_tex_params params=target->params;
        params.sampleable=true;params.renderable=true;
        params.blit_src=true;params.blit_dst=true;
        params.host_readable=false;params.host_writable=false;
        params.initial_data=NULL;params.import_handle=0;params.export_handle=0;
        if (!pl_tex_recreate(p->gpu,&s->texture,&params)) return -1;
        return i;
    }
    return -1;
}

static void viewer_copy_complete(struct priv *p, pl_tex output,
                                 const struct pl_swapchain_frame *target)
{
    /* Only encoded pixels in the SAME output color space are copied. Neither
     * the media ICC transform nor the image shader is run a second time. */
    bool full_copy = output && output->params.format==target->fbo->params.format &&
        output->params.w==target->fbo->params.w && output->params.h==target->fbo->params.h;
    if (!full_copy) {
        struct pl_frame background;
        pl_frame_from_swapchain(&background,target);
        struct pl_render_params params=p->pars->params;
        params.background=PL_CLEAR_COLOR;
        pl_render_image(p->rr,NULL,&background,&params);
    }
    if (!output || output->params.format!=target->fbo->params.format) return;
    struct vpf_mapping fit;
    if (!vpf_fit(output->params.w,output->params.h,target->fbo->params.w,
                 target->fbo->params.h,&fit)) return;
    pl_tex_blit(p->gpu,pl_tex_blit_params(
        .src=output,.dst=target->fbo,
        .dst_rc={lround(fit.x0),lround(fit.y0),0,lround(fit.x1),lround(fit.y1),1},
        .sample_mode=PL_TEX_SAMPLE_LINEAR));
}

static pl_tex viewer_fallback(struct priv *p,const struct pl_swapchain_frame *target)
{
    if (p->viewer_committed<0) return NULL;
    struct viewer_output *s=&p->viewer_output[p->viewer_committed];
    if (!pl_color_space_equal(&s->color,&target->color_space) ||
        !pl_color_repr_equal(&s->repr,&target->color_repr)) return NULL;
    return s->texture;
}
