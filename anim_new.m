// 冷启动遮罩动画（生成式，无图片资源）
@implementation LCNPShieldAnimationView {
    CAGradientLayer *_background;
    CAGradientLayer *_glow;
    CAShapeLayer *_ringTrack;
    CAShapeLayer *_ringArc;
    CALayer *_cluster;
    CALayer *_sweepHost;
    CAGradientLayer *_sweep;
    NSMutableArray<CALayer *> *_tiles;
    BOOL _animating;
    BOOL _didRun;
}

static const CGFloat LCNPTileSide = 58.0;
static const CGFloat LCNPTileGap = 9.0;
static const CGFloat LCNPTileRadius = 16.0;
static const CGFloat LCNPStep = 58.0 + 9.0;

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = [UIColor blackColor];
        [self buildLayers];
    }
    return self;
}

- (void)buildLayers {
    _background = [CAGradientLayer layer];
    _background.colors = @[
        (id)[UIColor colorWithRed:0.05 green:0.06 blue:0.24 alpha:1.0].CGColor,
        (id)[UIColor colorWithRed:0.16 green:0.11 blue:0.40 alpha:1.0].CGColor,
        (id)[UIColor colorWithRed:0.02 green:0.29 blue:0.40 alpha:1.0].CGColor,
    ];
    _background.locations = @[ @0.0, @0.46, @1.0 ];
    _background.startPoint = CGPointMake(0.15, 0.0);
    _background.endPoint = CGPointMake(0.9, 1.0);
    [self.layer addSublayer:_background];

    _glow = [CAGradientLayer layer];
    _glow.type = kCAGradientLayerRadial;
    _glow.colors = @[
        (id)[UIColor colorWithWhite:1.0 alpha:0.20].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
    ];
    _glow.locations = @[ @0.0, @1.0 ];
    [self.layer addSublayer:_glow];

    _ringTrack = [CAShapeLayer layer];
    _ringTrack.fillColor = [UIColor clearColor].CGColor;
    _ringTrack.strokeColor = [UIColor colorWithWhite:1.0 alpha:0.09].CGColor;
    _ringTrack.lineWidth = 1.0;
    [self.layer addSublayer:_ringTrack];

    _ringArc = [CAShapeLayer layer];
    _ringArc.fillColor = [UIColor clearColor].CGColor;
    _ringArc.strokeColor = [UIColor colorWithWhite:1.0 alpha:0.51].CGColor;
    _ringArc.lineWidth = 1.4;
    _ringArc.lineCap = kCALineCapRound;
    _ringArc.strokeStart = 0.0;
    _ringArc.strokeEnd = 0.19;
    [self.layer addSublayer:_ringArc];

    _cluster = [CALayer layer];
    [self.layer addSublayer:_cluster];
    _tiles = [NSMutableArray arrayWithCapacity:4];
    for (NSInteger i = 0; i < 4; i++) {
        CALayer *tile = [CALayer layer];
        tile.masksToBounds = YES;
        tile.cornerRadius = LCNPTileRadius;
        tile.borderWidth = 1.2;
        tile.borderColor = [UIColor colorWithWhite:1.0 alpha:0.59].CGColor;
        tile.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12].CGColor;
        tile.opacity = 0.0;
        CAGradientLayer *sheen = [CAGradientLayer layer];
        sheen.colors = @[
            (id)[UIColor colorWithWhite:1.0 alpha:0.24].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
        ];
        sheen.startPoint = CGPointMake(0.15, 0.0);
        sheen.endPoint = CGPointMake(0.85, 1.0);
        [tile addSublayer:sheen];
        [_cluster addSublayer:tile];
        [_tiles addObject:tile];
    }
}static const CGFloat LCNPClusterSide = 125.0; // 58*2 + 9

- (void)buildSweep {
    _sweepHost = [CALayer layer];
    _sweepHost.frame = CGRectMake(0, 0, LCNPClusterSide, LCNPClusterSide);
    _sweepHost.masksToBounds = YES;

    CALayer *mask = [CALayer layer];
    mask.frame = _sweepHost.bounds;
    for (NSInteger i = 0; i < 4; i++) {
        CGFloat dx = (i % 2 == 0) ? -1.0 : 1.0;
        CGFloat dy = (i < 2) ? -1.0 : 1.0;
        CALayer *hole = [CALayer layer];
        hole.frame = CGRectMake(LCNPClusterSide / 2.0 + dx * LCNPStep / 2.0 - LCNPTileSide / 2.0,
                                LCNPClusterSide / 2.0 + dy * LCNPStep / 2.0 - LCNPTileSide / 2.0,
                                LCNPTileSide, LCNPTileSide);
        hole.backgroundColor = [UIColor whiteColor].CGColor;
        hole.cornerRadius = LCNPTileRadius;
        hole.masksToBounds = YES;
        [mask addSublayer:hole];
    }
    _sweepHost.mask = mask;

    _sweep = [CAGradientLayer layer];
    _sweep.bounds = CGRectMake(0, 0, LCNPClusterSide, LCNPClusterSide);
    _sweep.position = CGPointMake(-LCNPClusterSide, LCNPClusterSide / 2.0);
    _sweep.colors = @[
        (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.26].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
    ];
    _sweep.locations = @[ @0.0, @0.5, @1.0 ];
    _sweep.startPoint = CGPointMake(0.0, 0.0);
    _sweep.endPoint = CGPointMake(1.0, 1.0);
    [_sweepHost addSublayer:_sweep];
    [_cluster addSublayer:_sweepHost];
}- (void)startAnimating {
    if (_animating) return;
    _animating = YES;
    if (!_didRun && self.bounds.size.width > 1.0) {
        _didRun = YES;
        [self runAnimations];
        return;
    }
    [self setNeedsLayout];
}

- (void)stopAnimating {
    for (CALayer *layer in @[ _background, _glow, _ringTrack, _ringArc, _cluster, _sweep ]) {
        [layer removeAllAnimations];
    }
    for (CALayer *tile in _tiles) {
        [tile removeAllAnimations];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGPoint center = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
    CGFloat ringRadius = LCNPClusterSide / 2.0 + 42.0;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _background.frame = self.bounds;
    _glow.frame = CGRectMake(center.x - 210.0, center.y - 210.0, 420.0, 420.0);
    for (CAShapeLayer *ring in @[ _ringTrack, _ringArc ]) {
        ring.bounds = self.bounds;
        ring.position = center;
        ring.path = [UIBezierPath bezierPathWithArcCenter:center
                                                   radius:ringRadius
                                               startAngle:-M_PI_2
                                                 endAngle:M_PI_2 * 3.0
                                                clockwise:YES]
                        .CGPath;
    }
    _cluster.bounds = CGRectMake(0, 0, LCNPClusterSide, LCNPClusterSide);
    _cluster.position = center;
    for (NSInteger i = 0; i < 4; i++) {
        CGFloat dx = (i % 2 == 0) ? -1.0 : 1.0;
        CGFloat dy = (i < 2) ? -1.0 : 1.0;
        _tiles[i].frame = CGRectMake(LCNPClusterSide / 2.0 + dx * LCNPStep / 2.0 - LCNPTileSide / 2.0,
                                     LCNPClusterSide / 2.0 + dy * LCNPStep / 2.0 - LCNPTileSide / 2.0,
                                     LCNPTileSide, LCNPTileSide);
    }
    [CATransaction commit];

    if (_animating && !_didRun) {
        _didRun = YES;
        [self runAnimations];
    }
}- (void)runAnimations {
    BOOL reduce = UIAccessibilityIsReduceMotionEnabled();
    CFTimeInterval base = CACurrentMediaTime();

    if (!reduce) {
        CABasicAnimation *breathe = [CABasicAnimation animationWithKeyPath:@"locations"];
        breathe.fromValue = @[ @0.0, @0.46, @1.0 ];
        breathe.toValue = @[ @0.07, @0.52, @0.93 ];
        breathe.duration = 2.8;
        breathe.autoreverses = YES;
        breathe.repeatCount = HUGE_VALF;
        breathe.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [_background addAnimation:breathe forKey:@"breathe"];

        CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:@"opacity"];
        pulse.fromValue = @0.55;
        pulse.toValue = @1.0;
        pulse.duration = 1.6;
        pulse.autoreverses = YES;
        pulse.repeatCount = HUGE_VALF;
        pulse.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [_glow addAnimation:pulse forKey:@"pulse"];

        CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
        spin.fromValue = @0.0;
        spin.toValue = @(M_PI * 2.0);
        spin.duration = 1.5;
        spin.repeatCount = HUGE_VALF;
        [_ringArc addAnimation:spin forKey:@"spin"];

        CAKeyframeAnimation *sweep = [CAKeyframeAnimation animationWithKeyPath:@"position.x"];
        sweep.values = @[ @(-LCNPClusterSide), @(LCNPClusterSide * 2.0), @(LCNPClusterSide * 2.0) ];
        sweep.keyTimes = @[ @0.0, @0.36, @1.0 ];
        sweep.duration = 2.6;
        sweep.beginTime = base + 0.52;
        sweep.repeatCount = HUGE_VALF;
        sweep.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [_sweep addAnimation:sweep forKey:@"sweep"];

        CABasicAnimation *rest = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
        rest.fromValue = @1.0;
        rest.toValue = @1.014;
        rest.duration = 2.4;
        rest.beginTime = base + 0.55;
        rest.autoreverses = YES;
        rest.repeatCount = HUGE_VALF;
        rest.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [_cluster addAnimation:rest forKey:@"rest"];
    }

    for (NSInteger i = 0; i < 4; i++) {
        CALayer *tile = _tiles[i];
        tile.opacity = 1.0;
        CFTimeInterval delay = base + (reduce ? 0.0 : 0.02 * i);
        if (!reduce) {
            CGFloat dx = (i % 2 == 0) ? -1.0 : 1.0;
            CGFloat dy = (i < 2) ? -1.0 : 1.0;
            CATransform3D from =
                CATransform3DConcat(CATransform3DMakeTranslation(dx * 44.0, dy * 44.0, 0.0),
                                    CATransform3DConcat(CATransform3DMakeRotation(dx * dy * 0.16, 0.0, 0.0, 1.0),
                                                        CATransform3DMakeScale(0.72, 0.72, 1.0)));
            CASpringAnimation *assemble = [CASpringAnimation animationWithKeyPath:@"transform"];
            assemble.fromValue = [NSValue valueWithCATransform3D:from];
            assemble.toValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
            assemble.mass = 1.0;
            assemble.stiffness = 260.0;
            assemble.damping = 19.0;
            assemble.initialVelocity = 0.0;
            assemble.duration = assemble.settlingDuration;
            assemble.beginTime = delay;
            assemble.fillMode = kCAFillModeBoth;
            [tile addAnimation:assemble forKey:@"assemble"];
        }
        CABasicAnimation *appear = [CABasicAnimation animationWithKeyPath:@"opacity"];
        appear.fromValue = @0.0;
        appear.toValue = @1.0;
        appear.duration = reduce ? 0.12 : 0.18;
        appear.beginTime = delay;
        appear.fillMode = kCAFillModeBoth;
        appear.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        [tile addAnimation:appear forKey:@"appear"];
    }
}

@end