#!/bin/bash
#
# TestFlight 自动发布脚本
#
# 使用方式:
#   ./tools/testflight.sh              # 完整流程: build number++ → 构建 → 上传
#   ./tools/testflight.sh build        # 只构建 IPA，不上传
#   ./tools/testflight.sh upload       # 上传已有的 IPA
#
# 认证方式 (二选一):
#   1. App Store Connect API Key (推荐，免交互):
#      在 https://appstoreconnect.apple.com/access/integrations/api 创建 Key
#      然后设置环境变量:
#        export ASC_KEY_ID="XXXXXXXXXX"
#        export ASC_ISSUER_ID="xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx"
#        export ASC_API_KEY_PATH="$HOME/.appstoreconnect/AuthKey_XXXXXXXXXX.p8"
#
#   2. Apple ID 登录 (会弹出 2FA 验证):
#      不设置上述环境变量即可，fastlane 会用 Appfile 中的 apple_id 登录
#

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$SCRIPT_DIR/../app"
REPO_DIR="$SCRIPT_DIR/.."
ACTION="beta"
CHANGELOG=""
RELEASE_TAG=""
TAG_PREFIX="testflight/v"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log()  { echo -e "${BLUE}[TestFlight]${NC} $1"; }
ok()   { echo -e "${GREEN}[TestFlight]${NC} $1"; }
warn() { echo -e "${YELLOW}[TestFlight]${NC} $1"; }
err()  { echo -e "${RED}[TestFlight]${NC} $1"; }

show_usage() {
    echo "用法: $0 [-m \"发布备注\"] [beta|build|upload]"
    echo ""
    echo "  beta    完整流程: build number++ → 构建 → 上传 (默认)"
    echo "  build   仅构建 IPA"
    echo "  upload  上传已有 IPA"
    echo ""
    echo "参数:"
    echo "  -m      TestFlight 发布备注（最多 100 字）"
    echo "  -h      显示帮助"
    echo ""
    echo "说明:"
    echo "  发布成功后自动创建 Git Tag: ${TAG_PREFIX}<version>-b<build>"
}

validate_changelog() {
    if [ -z "$CHANGELOG" ]; then
        return
    fi

    local length
    length=$(printf "%s" "$CHANGELOG" | wc -m | tr -d '[:space:]')
    if [ "$length" -gt 100 ]; then
        err "参数 -m 超出长度限制（最多 100 字，当前 ${length} 字）"
        exit 1
    fi
}

parse_args() {
    while getopts ":m:h" opt; do
        case "$opt" in
            m)
                CHANGELOG="$OPTARG"
                ;;
            h)
                show_usage
                exit 0
                ;;
            :)
                err "参数 -$OPTARG 需要一个值"
                show_usage
                exit 1
                ;;
            \?)
                err "未知参数: -$OPTARG"
                show_usage
                exit 1
                ;;
        esac
    done

    shift $((OPTIND - 1))
    if [ $# -gt 1 ]; then
        err "参数过多"
        show_usage
        exit 1
    fi

    if [ $# -eq 1 ]; then
        ACTION="$1"
    fi

    validate_changelog
}

# 前置检查
check_prerequisites() {
    if ! command -v fastlane &>/dev/null; then
        err "fastlane 未安装。请运行: brew install fastlane"
        exit 1
    fi

    if ! command -v xcodebuild &>/dev/null; then
        err "Xcode 命令行工具未安装"
        exit 1
    fi

    if [ ! -d "$PROJECT_DIR/Hemory.xcodeproj" ]; then
        err "找不到 Xcode 项目: $PROJECT_DIR/Hemory.xcodeproj"
        exit 1
    fi

    # 检查 Distribution 签名证书
    if ! security find-identity -v -p codesigning 2>/dev/null | grep -q "Apple Distribution"; then
        err "未找到 Apple Distribution 证书，无法上传 TestFlight"
        err "请参考 tools/testflight.md 创建并安装 Distribution 证书"
        exit 1
    fi
    ok "已找到 Apple Distribution 证书"
}

# 从 iOS App 的 Info.plist 读取版本号（唯一版本来源）
APP_PLIST="$PROJECT_DIR/Hemory/Info.plist"

get_version() {
    /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP_PLIST" 2>/dev/null
}

get_build() {
    /usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP_PLIST" 2>/dev/null
}

show_version_info() {
    log "当前版本: $(get_version) (Build $(get_build))"
}

# 自增 build number（所有 plist 同步更新，版本号不变）
increment_build() {
    local current_build new_build version
    current_build=$(get_build)
    new_build=$((current_build + 1))
    version=$(get_version)

    # 更新所有 Info.plist 的 build number
    for plist in \
        "$PROJECT_DIR/Hemory/Info.plist" \
        "$PROJECT_DIR/Hemory Watch App/Info.plist" \
        "$PROJECT_DIR/Hemory Watch Widget/Info.plist" \
        "$PROJECT_DIR/HemoryLiveActivity/Info.plist"; do
        if [ -f "$plist" ]; then
            if /usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$plist" &>/dev/null; then
                /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $new_build" "$plist"
            else
                /usr/libexec/PlistBuddy -c "Add :CFBundleVersion string $new_build" "$plist"
            fi
        fi
    done

    # 同步更新 pbxproj 中所有 target 的 CURRENT_PROJECT_VERSION
    cd "$PROJECT_DIR"
    agvtool new-version -all "$new_build" >/dev/null 2>&1
    cd - >/dev/null

    ok "版本: ${version}  Build: ${current_build} → ${new_build}"
}

# 检查 API Key 配置
check_auth() {
    if [ -n "$ASC_KEY_ID" ] && [ -n "$ASC_ISSUER_ID" ]; then
        if [ -n "$ASC_API_KEY_PATH" ] && [ -f "$ASC_API_KEY_PATH" ]; then
            ok "使用 App Store Connect API Key 认证"
            return
        elif [ -n "$ASC_KEY_CONTENT" ]; then
            ok "使用 App Store Connect API Key (内联) 认证"
            return
        fi
    fi
    warn "未配置 API Key，将使用 Apple ID 登录（可能需要 2FA 验证）"
    echo ""
    echo "  推荐配置 API Key 以实现免交互上传:"
    echo "  1. 前往 https://appstoreconnect.apple.com/access/integrations/api"
    echo "  2. 创建 API Key (权限: App Manager)"
    echo "  3. 下载 .p8 文件到 ~/.appstoreconnect/"
    echo "  4. 设置环境变量:"
    echo "     export ASC_KEY_ID=\"你的Key ID\""
    echo "     export ASC_ISSUER_ID=\"你的Issuer ID\""
    echo "     export ASC_API_KEY_PATH=\"\$HOME/.appstoreconnect/AuthKey_XXX.p8\""
    echo ""
}

run_fastlane() {
    local lane="$1"
    cd "$PROJECT_DIR"
    if [ -n "$CHANGELOG" ]; then
        TESTFLIGHT_CHANGELOG="$CHANGELOG" fastlane "$lane"
    else
        fastlane "$lane"
    fi
}

create_release_tag() {
    local version build tag_name head_commit

    if ! command -v git &>/dev/null; then
        warn "未找到 git，跳过版本 Tag 记录"
        return
    fi

    if ! git -C "$REPO_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        warn "当前目录不在 Git 仓库中，跳过版本 Tag 记录"
        return
    fi

    version=$(get_version)
    build=$(get_build)
    tag_name="${TAG_PREFIX}${version}-b${build}"

    if git -C "$REPO_DIR" rev-parse -q --verify "refs/tags/${tag_name}" >/dev/null 2>&1; then
        warn "版本 Tag 已存在: ${tag_name}"
        RELEASE_TAG="$tag_name"
        return
    fi

    head_commit=$(git -C "$REPO_DIR" rev-parse --short HEAD 2>/dev/null || echo "unknown")
    if ! git -C "$REPO_DIR" diff --quiet || ! git -C "$REPO_DIR" diff --cached --quiet; then
        warn "检测到未提交改动，Tag 将指向 HEAD 提交: ${head_commit}"
    fi

    if [ -n "$CHANGELOG" ]; then
        if git -C "$REPO_DIR" tag -a "$tag_name" \
            -m "TestFlight ${version} (Build ${build})" \
            -m "$CHANGELOG"; then
            RELEASE_TAG="$tag_name"
            ok "已创建版本 Tag: ${tag_name}"
            log "可执行推送命令: git -C \"$REPO_DIR\" push origin ${tag_name}"
        else
            warn "创建版本 Tag 失败: ${tag_name}"
        fi
    else
        if git -C "$REPO_DIR" tag -a "$tag_name" -m "TestFlight ${version} (Build ${build})"; then
            RELEASE_TAG="$tag_name"
            ok "已创建版本 Tag: ${tag_name}"
            log "可执行推送命令: git -C \"$REPO_DIR\" push origin ${tag_name}"
        else
            warn "创建版本 Tag 失败: ${tag_name}"
        fi
    fi
}

# 主流程
main() {
    echo ""
    echo "============================================"
    echo "  Hemory → TestFlight 自动发布"
    echo "============================================"
    echo ""

    check_prerequisites
    show_version_info

    case "$ACTION" in
        beta)
            log "完整流程: build number++ → 构建 → 上传 TestFlight"
            if [ -n "$CHANGELOG" ]; then
                log "发布备注: $CHANGELOG"
            fi
            check_auth
            echo ""
            read -p "确认发布到 TestFlight? (y/N) " -n 1 -r
            echo ""
            if [[ ! $REPLY =~ ^[Yy]$ ]]; then
                log "已取消"
                exit 0
            fi
            increment_build
            # 清理旧构建产物，避免上传过期 IPA
            rm -rf "$PROJECT_DIR/build/Hemory.ipa"
            run_fastlane beta
            create_release_tag
            ;;
        build)
            log "仅构建 IPA（不上传）"
            increment_build
            run_fastlane build
            ok "IPA 已导出到: $PROJECT_DIR/build/Hemory.ipa"
            ;;
        upload)
            log "上传已有 IPA 到 TestFlight"
            if [ -n "$CHANGELOG" ]; then
                log "发布备注: $CHANGELOG"
            fi
            if [ ! -f "$PROJECT_DIR/build/Hemory.ipa" ]; then
                err "IPA 不存在: $PROJECT_DIR/build/Hemory.ipa"
                err "请先运行: $0 build"
                exit 1
            fi
            check_auth
            run_fastlane upload
            create_release_tag
            ;;
        *)
            show_usage
            exit 1
            ;;
    esac

    echo ""
    ok "完成！"
    if [ "$ACTION" != "build" ]; then
        ok "请到 App Store Connect → TestFlight 查看构建状态"
        ok "https://appstoreconnect.apple.com/apps"
        if [ -n "$RELEASE_TAG" ]; then
            ok "版本 Tag: ${RELEASE_TAG}"
        fi
    fi
}

parse_args "$@"
main
