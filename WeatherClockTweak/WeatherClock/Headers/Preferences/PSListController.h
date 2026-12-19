#import <UIKit/UIKit.h>

// 编译期桩头：PSListController 由系统 Preferences 框架在运行时提供。
// 控制器子类只需要在编译期知道基类布局，链接阶段不强依赖该头。
@interface PSListController : UIViewController {
    NSMutableArray *_specifiers;
}
/// 表视图（系统 PSListController 的 table 属性，编译期声明供子类使用）
@property (nonatomic, readonly) UITableView *table;
- (NSArray *)loadSpecifiersFromPlistName:(NSString *)name target:(id)target;
- (id)specifierAtIndexPath:(NSIndexPath *)indexPath;
- (void)setPreferenceValue:(id)value specifier:(id)specifier;
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath;
/// 重新加载整个设置列表（恢复默认后刷新滑块显示）
- (void)reloadSpecifiers;
@end